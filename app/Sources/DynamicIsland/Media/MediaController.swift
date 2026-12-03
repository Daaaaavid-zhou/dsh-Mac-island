import AppKit
import Combine

/// 统一数据源：谁在出声就用谁——手动选过的源优先，其次是正在播放的网易云
/// （封面、歌词、控制都全），再其次是刚出声的任意应用；没有任何应用出声时就清空。
@MainActor
final class MediaController: ObservableObject {
    static let shared = MediaController()

    @Published private(set) var nowPlaying = NowPlaying()
    /// 从封面里抽出来的主色，给收起态的音波用。
    @Published private(set) var accent: NSColor = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1)
    /// 播放源选择器里可选的应用：网易云 + 最近用过的外部播放器。
    @Published private(set) var sources: [PlaybackSource] = []
    /// 当前显示的是哪个源：netease / 应用的 bundleID / 空。
    @Published private(set) var currentSourceID = ""
    private let bridge = MediaRemoteBridge.shared
    private let netease = NeteaseBridge.shared
    private var pollTimer: Timer?
    private var displayTimer: Timer?
    private var baseElapsed: Double = 0
    private var baseStamp = Date()
    /// 网易云进度每秒才刷新一次，而且会重复；本地时钟不能被它拽回去。
    private var lastNeteaseSeekAt: Date?
    /// 网易云按钮点击可能因为 CDP 短暂断连而丢失；用这个 token 做一次延迟复核。
    private var neteaseToggleToken = 0
    /// 展开时才算进度；收起态没有进度条，省掉每秒几次的插值刷新。
    private var active = false
    private var neteaseSub: AnyCancellable?
    private var coverSub: AnyCancellable?
    private var activitySub: AnyCancellable?
    private var latestNetease: NeteaseState?
    /// 同样是 willSet 时机问题：sink 里读 AudioActivity.shared.current 还是旧值，这里缓存新值。
    private var latestActivity: AudioActivity.Source?
    private var usingNetease = false
    private var lastAccentSource: NSImage?
    private var biliTimer: Timer?
    private var lastBiliElapsed: Double?
    private var lastBiliStamp: Date?
    /// 用户在封面上手动选过的源，优先于自动优先级；源消失时自动失效。
    private var preferredID: String?
    /// 手动切到某个正在静音的应用时的占位定时器：几秒内还没出声就撤掉。
    private var placeholderWork: DispatchWorkItem?
    /// Apple Music / Spotify：脚本拿到完整曲目信息，按非外部源处理，这样封面、歌词和进度都能复用。
    private let appleMusic = ScriptedMusicRemote.appleMusic
    private let spotify = ScriptedMusicRemote.spotify
    private var scriptedTimer: Timer?
    private var latestAppleMusic: ScriptedTrack?
    private var latestSpotify: ScriptedTrack?
    private var scriptedHold: ScriptedTrack?
    private var scriptedPolling = false
    private var usingScripted = false
    private var artworkKey = ""
    private var artworkTask: URLSessionDataTask?
    /// 暂停后仍然算「播放器还在」的应用：只认专门的音乐 / 视频客户端，浏览器不算。
    /// 顺序也是播放源列表里「已经打开的播放器」的展示顺序，B站排在最前。
    private static let mediaPlayerOrder: [String] = [
        "com.bilibili.bilibiliPC",
        "com.netease.163music",
        "com.apple.Music",
        "com.spotify.client",
        "com.apple.QuickTimePlayerX",
        "com.apple.TV",
        "com.apple.podcasts",
        "com.tencent.QQMusic",
        "com.colliderli.iina",
        "org.videolan.vlc",
        "com.tencent.kugou",
        "com.kuwo.mac"
    ]
    private static let mediaPlayerBundles = Set(mediaPlayerOrder)

    private init() {}

    func start() {
        // ISLAND_DEMO=1：不依赖任何真实数据源
        if Demo.enabled {
            nowPlaying = Demo.track()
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

        // MediaRemote 在这台机器上拿不到数据，没必要每秒钟问一次；放大到 30 秒兜底即可
        let poll = Timer(timeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { MediaController.shared.refresh() }
        }
        poll.tolerance = 5
        RunLoop.main.add(poll, forMode: .common)
        pollTimer = poll

        startDisplayTimer()
        refresh()
    }

    private func startDisplayTimer() {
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

    // MARK: - Apple Music / Spotify

    private func startScriptedPolling() {
        guard scriptedTimer == nil else { return }
        let timer = Timer(timeInterval: 1.2, repeats: true) { _ in
            MainActor.assumeIsolated { MediaController.shared.pollScripted() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        scriptedTimer = timer
        pollScripted()
    }

    private func pollScripted() {
        guard !scriptedPolling else { return }
        scriptedPolling = true
        let group = DispatchGroup()

        if appleMusic.isRunning {
            group.enter()
            appleMusic.snapshot { [weak self] track in
                self?.latestAppleMusic = track
                group.leave()
            }
        } else {
            latestAppleMusic = nil
        }
        if spotify.isRunning {
            group.enter()
            spotify.snapshot { [weak self] track in
                self?.latestSpotify = track
                group.leave()
            }
        } else {
            latestSpotify = nil
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            self.scriptedPolling = false
            self.acceptScripted()
        }
    }

    /// 脚本源暂停时把最后一首留给 applyPriority；播放器还在运行就显示暂停态。
    private func acceptScripted() {
        let playing = [latestAppleMusic, latestSpotify]
            .compactMap { $0 }
            .first { $0.playing }
        guard let playing else {
            scriptedHold = pausedScriptedTrack()
            recompute()
            return
        }
        scriptedHold = playing
        applyPriority()
    }

    /// 当前暂停的脚本曲目；优先当前源，其次任一仍在运行的脚本播放器。
    private func pausedScriptedTrack() -> ScriptedTrack? {
        if let current = scriptedTrack(for: currentSourceID), current.hasTrack, !current.playing {
            return current
        }
        return [latestAppleMusic, latestSpotify]
            .compactMap { $0 }
            .first { $0.hasTrack && !$0.playing && isRunningMediaPlayer($0.bundleID) }
    }

    /// 当前脚本源的最新快照；用来判断某个正在出声的应用是不是已经暂停的脚本源。
    private func scriptedTrack(for bundleID: String) -> ScriptedTrack? {
        if bundleID == appleMusic.bundleID { return latestAppleMusic }
        if bundleID == spotify.bundleID { return latestSpotify }
        return nil
    }

    private func applyScripted(_ track: ScriptedTrack) {
        guard track.hasTrack else { return }
        placeholderWork?.cancel()
        placeholderWork = nil
        usingNetease = false
        usingScripted = true
        stopBiliPolling()

        if currentSourceID == track.bundleID,
           nowPlaying.title == track.title,
           nowPlaying.artist == track.artist {
            var next = nowPlaying
            next.duration = track.duration
            next.elapsed = track.elapsed
            next.rate = track.playing ? 1 : 0
            if next.duration != nowPlaying.duration
                || abs(next.elapsed - nowPlaying.elapsed) > 0.4
                || next.rate != nowPlaying.rate {
                nowPlaying = next
                baseElapsed = track.elapsed
                baseStamp = Date()
            }
            return
        }

        currentSourceID = track.bundleID
        baseElapsed = track.elapsed
        baseStamp = Date()

        var next = nowPlaying
        if next.title != track.title || next.artist != track.artist {
            next = NowPlaying()
            // 新曲目必须重新取封面，否则切回同一首时会沿用旧的 artworkKey，封面停在应用图标上。
            artworkKey = ""
            artworkTask?.cancel()
        }
        next.title = track.title
        next.artist = track.artist
        next.album = track.album
        next.duration = track.duration
        next.elapsed = track.elapsed
        next.rate = track.playing ? 1 : 0
        // appName 留空：脚本源有完整曲目，按普通曲目显示封面、歌词和完整控制。
        next.appName = ""
        if next.artwork == nil,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.bundleID) {
            next.artwork = NSWorkspace.shared.icon(forFile: appURL.path)
        }
        nowPlaying = next
        updateAccent(next.artwork)
        loadArtwork(for: track)
    }

    private func loadArtwork(for track: ScriptedTrack) {
        let key = "\(track.kind.rawValue)|\(track.title)|\(track.artist)"
        guard key != artworkKey else { return }
        artworkKey = key
        artworkTask?.cancel()
        if let url = track.artworkURL {
            downloadArtwork(url, key: key)
            return
        }
        guard track.kind == .appleMusic else { return }
        // 先用 Music.app 自己保存的封面（本地文件和流媒体曲目都有原图），
        // 拿不到时才退回 iTunes 商店，并且必须歌名对得上，避免配错同名歌曲的封面。
        appleMusic.artwork { [weak self] image in
            guard let self, self.artworkKey == key else { return }
            if let image {
                self.nowPlaying.artwork = image
                self.updateAccent(image)
                return
            }
            self.iTunesArtworkURL(title: track.title, artist: track.artist) { [weak self] url in
                guard let self, let url else { return }
                self.downloadArtwork(url, key: key)
            }
        }
    }

    private func iTunesArtworkURL(title: String, artist: String, completion: @escaping (URL?) -> Void) {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: artist.isEmpty ? title : "\(title) \(artist)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
            // 中国区商店对不少中文歌返回空结果；美区目录通常能查到同一张封面。
            URLQueryItem(name: "country", value: "us")
        ]
        guard let url = components?.url else {
            completion(nil)
            return
        }
        let wantedTitle = MediaController.searchKey(title)
        let wantedArtist = MediaController.searchKey(artist)
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = object["results"] as? [[String: Any]] else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            // 只接受歌名对得上的结果（歌手能对上更好），宁可没有封面也不配错图。
            let matched = results.first { result in
                guard let name = result["trackName"] as? String,
                      MediaController.searchKey(name) == wantedTitle else { return false }
                guard !wantedArtist.isEmpty else { return true }
                let foundArtist = MediaController.searchKey(result["artistName"] as? String ?? "")
                return !foundArtist.isEmpty
                    && (foundArtist.contains(wantedArtist) || wantedArtist.contains(foundArtist))
            }
            guard let result = matched,
                  let raw = (result["artworkUrl600"] as? String)
                    ?? (result["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100bb", with: "600x600bb"),
                  let artwork = URL(string: raw) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            DispatchQueue.main.async { completion(artwork) }
        }.resume()
    }

    /// 搜索匹配用的归一化：忽略大小写、全半角、重音和标点空格。
    nonisolated private static func searchKey(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private func downloadArtwork(_ url: URL, key: String) {
        artworkTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.artworkKey == key else { return }
                self.nowPlaying.artwork = image
                self.updateAccent(image)
            }
        }
        artworkTask?.resume()
    }

    // MARK: - 数据落地

    /// 数据源选择：手动选过的源优先；其次谁在出声用谁；都安静时保留暂停画面，播放器退出后才清空。
    private func recompute() {
        applyPriority()
        rebuildSources()
    }

    private func applyPriority() {
        // 连接短暂抖动时仍保留上一首，NeteaseBridge 会在 5 秒后清空状态。
        let state = latestNetease
        let activity = latestActivity

        if let preferredID {
            if preferredID == "netease" {
                // 手动选过网易云：正在播放，或播放器还开着但已暂停，都留在岛上
                if let state, state.hasTrack, state.playing {
                    applyNetease(state)
                    return
                }
                if activity == nil, let state, state.hasTrack,
                   isRunningMediaPlayer("com.netease.163music") {
                    applyNetease(state)
                    return
                }
                self.preferredID = nil
            } else {
                if let activity, activity.bundleID == preferredID {
                    applyActivity(activity)
                    return
                }
                if let track = scriptedTrack(for: preferredID), track.hasTrack,
                   isRunningMediaPlayer(preferredID) {
                    applyScripted(track)
                    return
                }
                if preferredID == currentSourceID, nowPlaying.hasTrack,
                   isRunningMediaPlayer(preferredID) {
                    if keepPausedSnapshot() { return }
                }
                if AudioActivity.shared.recent.contains(where: { $0.bundleID == preferredID }) {
                    applyPreferredPlaceholder(preferredID)
                    return
                }
                self.preferredID = nil
            }
        }

        // 谁在出声就用谁：网易云在播就用它（有封面、歌词和控制），否则用刚出声的应用
        if let state, state.hasTrack, state.playing {
            applyNetease(state)
            return
        }
        // Apple Music / Spotify 正在播放时优先于普通外部源：脚本能拿到完整曲目和封面。
        if let track = scriptedHold, track.playing {
            applyScripted(track)
            return
        }
        if let activity {
            // 脚本源暂停后 CoreAudio 还会把它当成短暂出声；这时留给下面的暂停态。
            let pausedScripted = scriptedTrack(for: activity.bundleID).map { !$0.playing } ?? false
            if !pausedScripted {
                applyActivity(activity)
                return
            }
        }

        // 没有任何声音时不再直接清空：播放器还开着就保留最后一帧暂停态。
        // 只有所有媒体播放器都退出了，才回到「暂未播放 / 播放源」空态。
        if applyPausedFallback() { return }
        clearNowPlaying()
    }

    /// 暂停兜底：当前源还在运行就保留它，否则找仍在运行的网易云 / 脚本播放器。
    private func applyPausedFallback() -> Bool {
        if currentSourceID == "netease",
           let state = latestNetease, state.hasTrack,
           isRunningMediaPlayer("com.netease.163music") {
            applyNetease(state)
            return true
        }
        if let track = scriptedTrack(for: currentSourceID),
           track.hasTrack, isRunningMediaPlayer(track.bundleID) {
            applyScripted(track)
            return true
        }
        if !currentSourceID.isEmpty, nowPlaying.hasTrack, isRunningMediaPlayer(currentSourceID) {
            return keepPausedSnapshot()
        }
        if let state = latestNetease, state.hasTrack,
           isRunningMediaPlayer("com.netease.163music") {
            applyNetease(state)
            return true
        }
        if let track = pausedScriptedTrack() {
            applyScripted(track)
            return true
        }
        return false
    }

    /// 保留上一帧的画面，只把播放状态改成暂停；B站顺便补一次时长。
    @discardableResult
    private func keepPausedSnapshot() -> Bool {
        guard nowPlaying.hasTrack else { return false }
        var paused = nowPlaying
        paused.rate = 0
        if currentSourceID == BiliRemote.bundleID, let snapshot = BiliRemote.shared.snapshot() {
            paused.duration = snapshot.duration
            paused.elapsed = snapshot.elapsed
        }
        usingNetease = false
        usingScripted = false
        baseElapsed = paused.elapsed
        baseStamp = Date()
        if currentSourceID == BiliRemote.bundleID {
            lastBiliElapsed = paused.elapsed
            lastBiliStamp = Date()
            if active { startBiliPolling() }
        }
        nowPlaying = paused
        return true
    }

    /// 暂停后是否还认为这个应用是「媒体播放器」。只认专门的客户端，不认浏览器。
    private func isRunningMediaPlayer(_ bundleID: String) -> Bool {
        let id = bundleID == "netease"
            ? "com.netease.163music"
            : AudioActivity.normalizedBundleID(bundleID)
        guard Self.mediaPlayerBundles.contains(id) else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { !$0.isTerminated }
    }

    /// 所有音源都安静了：把岛上内容清空（「只要有声音就显示，没声音就消失」）。
    private func clearNowPlaying() {
        placeholderWork?.cancel()
        placeholderWork = nil
        preferredID = nil
        scriptedHold = nil
        usingScripted = false
        artworkKey = ""
        artworkTask?.cancel()
        stopBiliPolling()
        lastBiliElapsed = nil
        lastBiliStamp = nil
        guard nowPlaying.hasTrack || usingNetease else { return }
        usingNetease = false
        lastAccentSource = nil
        currentSourceID = ""
        baseElapsed = 0
        nowPlaying = NowPlaying()
    }

    /// 选中的外部应用此刻没有音频输出：先把它带到前台，界面上给一个「已切换」的占位，
    /// 等它真的出声后再换成实际内容。
    private func applyPreferredPlaceholder(_ bundleID: String) {
        guard let entry = AudioActivity.shared.recent.first(where: { $0.bundleID == bundleID }),
              !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
            preferredID = nil
            return
        }
        // 这个应用一直没出声的话，6 秒后按「没声音就消失」撤掉占位
        schedulePlaceholderExpiry(bundleID)
        var next = NowPlaying()
        next.title = entry.name
        next.artist = "已切换 · 播放后显示内容"
        next.appName = entry.name
        next.artwork = AudioActivity.shared.icon(forBundleID: bundleID)
        next.rate = 0
        usingNetease = false
        baseElapsed = 0
        baseStamp = Date()
        currentSourceID = bundleID
        nowPlaying = next
        updateAccent(next.artwork)
    }

    /// 手动选中的源 6 秒内一直没有声音输出，就当没声音处理，把这个选择撤掉。
    private func schedulePlaceholderExpiry(_ bundleID: String) {
        placeholderWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.preferredID == bundleID else { return }
                self.preferredID = nil
                self.recompute()
            }
        }
        placeholderWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    /// 播放源列表：网易云在最前，其余按最近使用排序，最多四个。
    private func rebuildSources() {
        var list: [PlaybackSource] = []
        var seen = Set<String>()
        let current = AudioActivity.normalizedBundleID(currentSourceID)

        // 注意：@Published 在 willSet 阶段发通知，sink 里读 netease.state 拿到的还是旧值，
        // 所以这里必须用订阅缓存下来的 latestNetease。
        if let latest = latestNetease, latest.hasTrack, latest.playing {
            seen.insert("netease")
            list.append(PlaybackSource(
                id: "netease",
                name: "网易云音乐",
                icon: AudioActivity.shared.icon(forBundleID: "com.netease.163music"),
                isCurrent: currentSourceID == "netease"
            ))
        }
        // 网易云开着但暂停 / 还没选歌时也要出现在播放源里，点一下就能把它带到前台。
        if isRunningMediaPlayer("netease"), seen.insert("netease").inserted {
            list.append(PlaybackSource(
                id: "netease",
                name: "网易云音乐",
                icon: AudioActivity.shared.icon(forBundleID: "com.netease.163music"),
                isCurrent: currentSourceID == "netease"
            ))
        }
        if let activity = latestActivity {
            let id = AudioActivity.normalizedBundleID(activity.bundleID)
            if seen.insert(id).inserted {
                list.append(PlaybackSource(
                    id: id,
                    name: activity.name,
                    icon: activity.icon ?? AudioActivity.shared.icon(forBundleID: id),
                    isCurrent: current == id
                ))
            }
        }
        // 已经打开、但还没出声的播放器也要出现在列表里：B站、音乐等应用开着
        // 就能在空态直接点它，不用先播一遍让它进入 recent。
        for bundleID in Self.mediaPlayerOrder {
            guard bundleID != NeteaseBridge.bundleID,
                  isRunningMediaPlayer(bundleID) else { continue }
            let id = AudioActivity.normalizedBundleID(bundleID)
            guard seen.insert(id).inserted else { continue }
            let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first?.localizedName ?? id
            list.append(PlaybackSource(
                id: id,
                name: name,
                icon: AudioActivity.shared.icon(forBundleID: id),
                isCurrent: current == id
            ))
        }
        for known in AudioActivity.shared.recent {
            // 旧的 UserDefaults 里可能同时有宿主和 Helper；这里再按宿主 id 去一次重。
            let id = AudioActivity.normalizedBundleID(known.bundleID)
            guard seen.insert(id).inserted else { continue }
            list.append(PlaybackSource(
                id: id,
                name: known.name,
                icon: AudioActivity.shared.icon(forBundleID: id),
                isCurrent: current == id
            ))
        }
        if sources != list { sources = list }
    }

    /// 点播放源图标只切显示，不替用户按播放 / 暂停：
    /// 选到没在播放的网易云不会占岛，选到外部应用则把它带到前台并等它自己出声。
    func selectSource(_ id: String) {
        // 点播放源图标先打开对应软件；即使它已经是当前源，也把窗口带到前台。
        activateSourceApp(id)
        guard id != currentSourceID else { return }
        preferredID = id
        recompute()
    }

    /// 播放源列表的点击语义是「打开这个软件」，不只是切显示。
    private func activateSourceApp(_ id: String) {
        let bundleID = id == "netease" ? NeteaseBridge.bundleID : id
        // 已经开着的应用用 openApplication 再激活一次最稳；直接 activate 在
        // 非激活面板里发出的点击有时会被系统忽略。
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
            return
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            app.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        }
    }

    /// 外部来源：有窗口标题就显示标题（视频名 / 网页标题），否则退回应用名。
    /// B站额外从辅助功能树里补上进度和总时长，这样岛上才有可拖的进度条。
    private func applyActivity(_ source: AudioActivity.Source) {
        placeholderWork?.cancel()
        placeholderWork = nil
        let appName = source.name
        let contentTitle = (source.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = contentTitle.isEmpty ? appName : contentTitle
        let artist = contentTitle.isEmpty ? "正在播放声音" : appName
        let isBili = source.bundleID == BiliRemote.bundleID
        usingScripted = false
        if !isBili { stopBiliPolling() }
        let snapshot = isBili ? BiliRemote.shared.snapshot() : nil
        let hasAudio = latestActivity?.bundleID == source.bundleID
        let sameContent = !usingNetease && nowPlaying.appName == appName && nowPlaying.title == title
            && nowPlaying.artwork != nil

        // 同一个 B站视频：保留播放/暂停状态，只把 AX 读到的时间写进去。
        if sameContent, nowPlaying.rate > 0 || (isBili && !hasAudio) {
            if isBili, let snapshot {
                var next = nowPlaying
                next.duration = snapshot.duration
                next.elapsed = snapshot.elapsed
                if !hasAudio { next.rate = 0 }
                nowPlaying = next
                baseElapsed = snapshot.elapsed
                baseStamp = Date()
                lastBiliElapsed = snapshot.elapsed
                lastBiliStamp = Date()
                if active { startBiliPolling() }
            }
            return
        }

        var next = NowPlaying()
        next.title = title
        next.artist = artist
        next.appName = appName
        next.artwork = source.icon
        next.duration = snapshot?.duration ?? 0
        next.elapsed = snapshot?.elapsed ?? 0
        next.rate = hasAudio ? 1 : (isBili ? 0 : 1)
        usingNetease = false
        currentSourceID = source.bundleID
        baseElapsed = next.elapsed
        baseStamp = Date()
        if isBili, let snapshot {
            lastBiliElapsed = snapshot.elapsed
            lastBiliStamp = Date()
        }
        nowPlaying = next
        updateAccent(source.icon)
        if isBili, active { startBiliPolling() }
    }

    private func applyNetease(_ state: NeteaseState) {
        guard state.hasTrack else {
            if usingNetease {
                usingNetease = false
                baseElapsed = 0
                nowPlaying = NowPlaying()
            }
            return
        }
        placeholderWork?.cancel()
        placeholderWork = nil
        let wasUsingNetease = usingNetease
        let wasPlaying = nowPlaying.rate > 0.01
        let isNewTrack = !wasUsingNetease
            || nowPlaying.title != state.title
            || nowPlaying.artist != state.artist
            || abs(nowPlaying.duration - state.duration) > 0.5
        let localElapsed = wasUsingNetease
            ? baseElapsed + Date().timeIntervalSince(baseStamp) * nowPlaying.rate
            : state.elapsed
        let seekRecent = lastNeteaseSeekAt.map { Date().timeIntervalSince($0) < 2.0 } ?? false
        // 暂停时以网易云为准；换歌、第一次接管、外部跳转（超过 1.6 秒）也重新对齐。
        // 其余情况保留本地时钟，忽略它每秒一次、还可能重复的旧进度，
        // 否则每轮轮询都会把当前歌词往回拽一次。
        let shouldSnap = isNewTrack
            || !wasUsingNetease
            || (!state.playing && wasPlaying)
            || (!seekRecent && abs(state.elapsed - localElapsed) > 1.6)
        if shouldSnap {
            baseElapsed = state.elapsed
            baseStamp = Date()
        }
        usingNetease = true
        usingScripted = false
        stopBiliPolling()
        currentSourceID = "netease"
        var next = nowPlaying
        if isNewTrack { next = NowPlaying() }
        next.title = state.title
        next.artist = state.artist
        next.duration = state.duration
        let displayElapsed = shouldSnap ? state.elapsed : localElapsed
        next.elapsed = state.duration > 0
            ? min(max(displayElapsed, 0), state.duration)
            : max(displayElapsed, 0)
        next.rate = state.playing ? 1 : 0
        next.artwork = netease.cover
        nowPlaying = next
        updateAccent(netease.cover)
    }

    /// 封面换了就重新取主色。
    private func updateAccent(_ image: NSImage?) {
        guard image !== lastAccentSource else { return }
        lastAccentSource = image
        guard let image, let color = MediaController.dominantColor(of: image) else { return }
        accent = color
    }

    /// 取封面主色：按饱和度加权平均，再把亮度拉回黑底上看得见的区间。
    /// 直接缩到 32x32 再采样，避免整张 TIFF 展开（原图 1000px 时峰值会多占好几 MB）。
    static func dominantColor(of image: NSImage) -> NSColor? {
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side,
            bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var r = 0.0, g = 0.0, b = 0.0, weightSum = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let rr = Double(pixels[index]) / 255
            let gg = Double(pixels[index + 1]) / 255
            let bb = Double(pixels[index + 2]) / 255
            let hi = max(rr, max(gg, bb))
            let lo = min(rr, min(gg, bb))
            let sat = hi <= 0 ? 0 : (hi - lo) / hi
            let weight = (0.2 + sat) * (0.15 + hi * 0.85)
            r += rr * weight; g += gg * weight; b += bb * weight; weightSum += weight
        }
        guard weightSum > 0 else { return nil }
        r /= weightSum; g /= weightSum; b /= weightSum
        let base = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        // 灰封面上取不到有意义的色相，直接退回默认蓝
        guard saturation > 0.08 else { return nil }
        return NSColor(
            calibratedHue: hue,
            saturation: min(1, max(saturation * 1.15, 0.55)),
            brightness: min(0.95, max(brightness, 0.78)),
            alpha: 1
        )
    }

    func refresh() {
        guard !usingNetease, !usingScripted, !nowPlaying.isExternal else { return }
        bridge.fetchInfo { [weak self] raw in
            Task { @MainActor in
                guard let self else { return }
                let parsed = NowPlaying.parse(raw)
                if parsed.title != self.nowPlaying.title || parsed.artist != self.nowPlaying.artist {
                    self.baseElapsed = parsed.elapsed
                    self.baseStamp = Date()
                }
                if !parsed.hasTrack {
                    self.nowPlaying = parsed
                    return
                }
                self.baseElapsed = parsed.elapsed
                self.baseStamp = Date()
                self.nowPlaying = parsed
            }
        }
    }

    private func tick() {
        guard active, nowPlaying.hasTrack, nowPlaying.rate > 0.01 else { return }
        let elapsed = baseElapsed + Date().timeIntervalSince(baseStamp) * nowPlaying.rate
        // 0.12 秒一档，歌词滚动比 0.3 秒一档顺很多；只在展开态跑，开销可接受。
        if abs(elapsed - nowPlaying.elapsed) > 0.12 {
            nowPlaying.elapsed = nowPlaying.duration > 0 ? min(elapsed, nowPlaying.duration) : elapsed
        }
    }

    // MARK: - B站

    private func startBiliPolling() {
        guard active, currentSourceID == BiliRemote.bundleID, biliTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { MediaController.shared.refreshBili() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        biliTimer = timer
    }

    private func stopBiliPolling() {
        biliTimer?.invalidate()
        biliTimer = nil
    }

    private func refreshBili() {
        guard currentSourceID == BiliRemote.bundleID, let snapshot = BiliRemote.shared.snapshot() else { return }
        let now = Date()
        var next = nowPlaying
        next.duration = snapshot.duration
        next.elapsed = snapshot.elapsed
        // 用两次采样的位移判断播放/暂停；跳转会产生大跳变，不参与判断。
        if let last = lastBiliElapsed, let stamp = lastBiliStamp {
            let interval = now.timeIntervalSince(stamp)
            let delta = snapshot.elapsed - last
            if interval > 0.4, abs(delta) < 5 {
                next.rate = delta > 0.15 ? 1 : 0
            }
        } else {
            next.rate = 1
        }
        lastBiliElapsed = snapshot.elapsed
        lastBiliStamp = now
        if next.duration != nowPlaying.duration || abs(next.elapsed - nowPlaying.elapsed) > 0.4
            || next.rate != nowPlaying.rate {
            nowPlaying = next
            baseElapsed = snapshot.elapsed
            baseStamp = now
        }
    }

    // MARK: - 控制

    func togglePlayPause() {
        if let remote = activeScriptedRemote {
            remote.toggle()
            nowPlaying.rate = nowPlaying.rate > 0 ? 0 : 1
            baseElapsed = nowPlaying.elapsed
            baseStamp = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.pollScripted() }
            return
        }
        if currentSourceID == BiliRemote.bundleID {
            guard BiliRemote.shared.toggle() else {
                DebugLog.line("bili toggle failed")
                return
            }
            nowPlaying.rate = nowPlaying.rate > 0 ? 0 : 1
            baseElapsed = nowPlaying.elapsed
            baseStamp = Date()
            lastBiliElapsed = nowPlaying.elapsed
            lastBiliStamp = Date()
            return
        }
        if usingNetease {
            let expectedPlaying = nowPlaying.rate <= 0
            baseElapsed = nowPlaying.elapsed
            netease.togglePlayPause()
            nowPlaying.rate = expectedPlaying ? 1 : 0
            baseStamp = Date()
            verifyNeteaseToggle(expectedPlaying: expectedPlaying)
            return
        }
        bridge.send(.togglePlayPause)
        nowPlaying.rate = nowPlaying.rate > 0 ? 0 : 1
        baseStamp = Date()
        scheduleRefresh()
    }

    /// 网易云按钮是异步点击：CDP 断连或页面重挂载时可能丢一次，UI 却已经翻成相反状态，
    /// 于是出现「显示在播、其实没声音」。两秒后核对一次，真的丢了就补发一次；
    /// 还失败就把 UI 拉回实际状态，避免一直骗用户。
    private func verifyNeteaseToggle(expectedPlaying: Bool) {
        neteaseToggleToken += 1
        let token = neteaseToggleToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self, token == self.neteaseToggleToken, self.usingNetease else { return }
            guard self.netease.state.playing != expectedPlaying else { return }
            DebugLog.line("netease toggle lost; retry expected=\(expectedPlaying)")
            self.baseElapsed = self.nowPlaying.elapsed
            self.netease.togglePlayPause()
            self.nowPlaying.rate = expectedPlaying ? 1 : 0
            self.baseStamp = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self, token == self.neteaseToggleToken else { return }
                guard self.netease.state.playing != expectedPlaying else { return }
                DebugLog.line("netease toggle still mismatched; sync UI to actual")
                self.nowPlaying.rate = self.netease.state.playing ? 1 : 0
                self.baseElapsed = self.nowPlaying.elapsed
                self.baseStamp = Date()
            }
        }
    }

    func next() {
        if let remote = activeScriptedRemote {
            remote.next()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.pollScripted() }
            return
        }
        if usingNetease { netease.next(); return }
        bridge.send(.nextTrack)
        scheduleRefresh(delay: 0.5)
    }

    func previous() {
        if let remote = activeScriptedRemote {
            remote.previous()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.pollScripted() }
            return
        }
        if usingNetease { netease.previous(); return }
        bridge.send(.previousTrack)
        scheduleRefresh(delay: 0.5)
    }

    private var activeScriptedRemote: ScriptedMusicRemote? {
        if currentSourceID == appleMusic.bundleID { return appleMusic }
        if currentSourceID == spotify.bundleID { return spotify }
        return nil
    }

    func seek(to seconds: Double) {
        if let remote = activeScriptedRemote {
            let target = nowPlaying.duration > 0 ? min(max(0, seconds), nowPlaying.duration) : max(0, seconds)
            nowPlaying.elapsed = target
            baseElapsed = target
            baseStamp = Date()
            remote.seek(to: target)
            return
        }
        if nowPlaying.isExternal { return }
        nowPlaying.elapsed = seconds
        baseElapsed = seconds
        baseStamp = Date()
        if usingNetease {
            // 网易云进度条 1 秒后才回传新位置；这段时间先信本地目标，不然歌词会先跳回旧位置。
            lastNeteaseSeekAt = Date()
            netease.seek(to: seconds)
            return
        }
        bridge.seek(to: seconds)
    }

    private func scheduleRefresh(delay: TimeInterval = 0.2) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }
}