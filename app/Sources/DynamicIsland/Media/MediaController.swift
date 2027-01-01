import AppKit
import Combine

/// 统一数据源：谁在出声就用谁——手动选过的源优先，其次所有正在播放的源里
/// 最后开始播放的那个（网易云/脚本播放器/B站/普通外部应用一起比较）；
/// 没有任何应用出声时保留暂停画面。
@MainActor
final class MediaController: ObservableObject {
    static let shared = MediaController()

    @Published var nowPlaying = NowPlaying()
    /// 从封面里抽出来的主色，给收起态的音波用。
    @Published var accent: NSColor = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1)
    /// 液态玻璃随媒体取色：真实封面优先；没有封面时从当前媒体源的应用图标取色，取不到才回落月白。
    @Published var glassRecipe: GlassTintRecipe?
    /// 播放源选择器里可选的应用：网易云 + 最近用过的外部播放器。
    @Published var sources: [PlaybackSource] = []
    /// 当前显示的是哪个源：netease / 应用的 bundleID / 空。
    @Published var currentSourceID = ""
    let bridge = MediaRemoteBridge.shared
    let netease = NeteaseBridge.shared
    var pollTimer: Timer?
    var displayTimer: Timer?
    var baseElapsed: Double = 0
    var baseStamp = Date()
    /// 网易云进度每秒才刷新一次，而且会重复；本地时钟不能被它拽回去。
    var lastNeteaseSeekAt: Date?
    /// 网易云歌词页上一行的起始时间，用来在换行时对齐本地时钟。
    var lastNeteaseLyricTime: Double = -1
    /// 网易云按钮点击可能因为 CDP 短暂断连而丢失；用这个 token 做一次延迟复核。
    var neteaseToggleToken = 0
    /// 刚点播放时先冻结进度和歌词，等网易云进度真的前进再走。
    /// 否则按钮已经翻成「播放中」、网易云还在缓冲，歌词会先跑一段再被拽回来。
    var neteaseAwaitingStart = false
    var neteaseAwaitStartAt = Date.distantPast
    /// 点击播放那一刻网易云报的进度；用来判断它是否真的开始走。
    var neteaseClickElapsed: Double = 0
    /// 展开时才算进度；收起态没有进度条，省掉每秒几次的插值刷新。
    var active = false
    var neteaseSub: AnyCancellable?
    var coverSub: AnyCancellable?
    var activitySub: AnyCancellable?
    var latestNetease: NeteaseState?
    /// 同样是 willSet 时机问题：sink 里读 AudioActivity.shared.current 还是旧值，这里缓存新值。
    var latestActivity: AudioActivity.Source?
    var usingNetease = false
    /// 没有封面 / 封面取不到颜色时的回退色（也是默认蓝）。
    static let defaultAccent = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1)
    /// 上一张参与取色的封面，避免同一张封面在每次轮询时重复计算。
    var lastAccentSource: NSImage?
    /// 上次取色对应的「播放源 + 曲目」；换源时即使复用同一个 NSImage 也要重算。
    var accentKey = ""
    var biliTimer: Timer?
    var lastBiliElapsed: Double?
    var lastBiliStamp: Date?
    /// 用户在封面上手动选过的源，优先于自动优先级；源消失时自动失效。
    var preferredID: String?
    /// 手动切到某个正在静音的应用时的占位定时器：几秒内还没出声就撤掉。
    var placeholderWork: DispatchWorkItem?
    /// Apple Music / Spotify：脚本拿到完整曲目信息，按非外部源处理，这样封面、歌词和进度都能复用。
    let appleMusic = ScriptedMusicRemote.appleMusic
    let spotify = ScriptedMusicRemote.spotify
    var scriptedTimer: Timer?
    var latestAppleMusic: ScriptedTrack?
    var latestSpotify: ScriptedTrack?
    /// QQ音乐 / 酷狗：MediaRemote 只暴露当前一个 Now Playing 应用。
    var latestThirdParty: ScriptedTrack?
    var scriptedHold: ScriptedTrack?
    /// 每个声音源开始播放的时间；同一源暂停后重新播放会刷新。
    var sourceStartedAt: [String: Date] = [:]
    /// 上一个采样里各源是否在播放，用来识别 false -> true 的起点。
    var sourceWasPlaying: [String: Bool] = [:]
    var scriptedPolling = false
    var usingScripted = false
    var artworkKey = ""
    var artworkTask: URLSessionDataTask?
    /// 暂停后仍然算「播放器还在」的应用：只认专门的音乐 / 视频客户端，浏览器不算。
    /// 顺序也是播放源列表里「已经打开的播放器」的展示顺序，B站排在最前。
    static let mediaPlayerOrder: [String] = [
        "com.bilibili.bilibiliPC",
        "com.netease.163music",
        "com.apple.Music",
        "com.spotify.client",
        "com.apple.QuickTimePlayerX",
        "com.apple.TV",
        "com.apple.podcasts",
        "com.tencent.QQMusicMac",
        "com.kugou.mac.Music",
        "com.colliderli.iina",
        "org.videolan.vlc",
        "com.kuwo.mac"
    ]
    static let mediaPlayerBundles = Set(mediaPlayerOrder)

    private init() {}

    /// 设置页预览：真实播放为空时展示稳定的示例曲目，不影响全局播放源。
    static func makePreview() -> MediaController {
        let controller = MediaController()
        let track = Demo.track()
        controller.nowPlaying = track
        controller.updateAccent(track.artwork)
        return controller
    }

    func start() {
        // ISLAND_DEMO=1：不依赖任何真实数据源
        if Demo.enabled {
            nowPlaying = Demo.track()
            updateAccent(nowPlaying.artwork)
            baseElapsed = nowPlaying.elapsed
            baseStamp = Date()
            startDisplayTimer()
            return
        }

        netease.start()
        neteaseSub = netease.$state.sink { [weak self] state in
            guard let self else { return }
            self.latestNetease = state
            self.recompute()
        }

        coverSub = netease.$cover.sink { [weak self] image in
            guard let self, self.usingNetease else { return }
            if self.nowPlaying.artwork != image { self.nowPlaying.artwork = image }
            self.updateAccent(image)
        }

        // 通用来源：CoreAudio 检测哪家应用刚开始出声（没有曲目信息，所以不会有歌词）
        AudioActivity.shared.start()
        activitySub = AudioActivity.shared.$current
            .sink { [weak self] source in
                guard let self else { return }
                self.latestActivity = source
                // 手动选的是 A，结果 B 开始出声了：让位给自动优先级
                if let source, let preferred = self.preferredID,
                   preferred != "netease", preferred != source.bundleID {
                    self.preferredID = nil
                }
                self.recompute()
            }

        startScriptedPolling()

        // 通用 MediaRemote 只作兜底；三家音乐客户端走 startScriptedPolling 的高频轮询。
        // 这里放大到 30 秒，避免和脚本源抢同一个 Now Playing。
        let poll = Timer(timeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { MediaController.shared.refresh() }
        }
        poll.tolerance = 5
        RunLoop.main.add(poll, forMode: .common)
        pollTimer = poll

        startDisplayTimer()
        refresh()
    }

    func startDisplayTimer() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { MediaController.shared.tick() }
        }
        timer.tolerance = 0.06
        RunLoop.main.add(timer, forMode: .common)
        displayTimer = timer
    }

    /// 只有展开时才需要进度插值，收起态直接停掉。
    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        guard value else {
            stopBiliPolling()
            return
        }
        baseStamp = Date()
        baseElapsed = nowPlaying.elapsed
        refresh()
        if currentSourceID == BiliRemote.bundleID {
            refreshBili()
            startBiliPolling()
        }
    }
}
