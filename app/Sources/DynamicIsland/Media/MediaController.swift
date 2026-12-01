import AppKit
import Combine

/// 统一数据源：谁在出声就用谁——手动选过的源优先，其次是正在播放的网易云
/// （封面、歌词、控制都全），再其次是刚出声的任意应用；没有任何应用出声时就清空。
@MainActor
final class MediaController: ObservableObject {
    static let shared = MediaController()

    /// 默认强调色：灰封面、对比度不足或取色失败时回退到这里。
    static let defaultAccent = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1)

    @Published private(set) var nowPlaying = NowPlaying()
    /// 从封面里抽出来的主色，给收起态的音波、边缘柔光和导航选中态用。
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
    /// 用户在封面上手动选过的源，优先于自动优先级；源消失时自动失效。
    private var preferredID: String?
    /// 手动切到某个正在静音的应用时的占位定时器：几秒内还没出声就撤掉。
    private var placeholderWork: DispatchWorkItem?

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
        guard value else { return }
        baseStamp = Date()
        baseElapsed = nowPlaying.elapsed
        refresh()
    }

    // MARK: - 数据落地

    /// 数据源选择：手动选过的源优先；其次谁在出声用谁；都安静时停在网易云的那一首（不自动播放）。
    private func recompute() {
        applyPriority()
        rebuildSources()
    }

    private func applyPriority() {
        let state = netease.connected ? latestNetease : nil
        let activity = latestActivity

        if let preferredID {
            if preferredID == "netease" {
                // 手动选过网易云：只要它有曲目就留在岛上，暂停时也停在那一首
                if let state, state.hasTrack {
                    applyNetease(state)
                    return
                }
                self.preferredID = nil
            } else {
                if let activity, activity.bundleID == preferredID {
                    applyActivity(activity)
                    return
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
        if let activity {
            applyActivity(activity)
            return
        }
        // 别的声音都停了，但网易云里还停着一首歌：保留暂停画面，等用户自己继续
        if let state, state.hasTrack {
            applyNetease(state)
            return
        }
        // 真的什么都没有：清空
        clearNowPlaying()
    }

    /// 所有音源都安静了：把岛上内容清空（「只要有声音就显示，没声音就消失」）。
    private func clearNowPlaying() {
        placeholderWork?.cancel()
        placeholderWork = nil
        preferredID = nil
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

        // 注意：@Published 在 willSet 阶段发通知，sink 里读 netease.state 拿到的还是旧值，
        // 所以这里必须用订阅缓存下来的 latestNetease。
        if netease.connected, let latest = latestNetease, latest.hasTrack {
            seen.insert("netease")
            list.append(PlaybackSource(
                id: "netease",
                name: "网易云音乐",
                icon: AudioActivity.shared.icon(forBundleID: "com.netease.163music"),
                isCurrent: currentSourceID == "netease"
            ))
        }
        if let activity = latestActivity, seen.insert(activity.bundleID).inserted {
            list.append(PlaybackSource(
                id: activity.bundleID,
                name: activity.name,
                icon: activity.icon ?? AudioActivity.shared.icon(forBundleID: activity.bundleID),
                isCurrent: currentSourceID == activity.bundleID
            ))
        }
        for known in AudioActivity.shared.recent where seen.insert(known.bundleID).inserted {
            list.append(PlaybackSource(
                id: known.bundleID,
                name: known.name,
                icon: AudioActivity.shared.icon(forBundleID: known.bundleID),
                isCurrent: currentSourceID == known.bundleID
            ))
        }
        let capped = Array(list.prefix(4))
        if sources != capped { sources = capped }
    }

    /// 点播放源图标只切显示，不替用户按播放 / 暂停：
    /// 选到暂停中的网易云就停在暂停画面，选到外部应用则把它带到前台并等它自己出声。
    func selectSource(_ id: String) {
        guard id != currentSourceID else { return }
        preferredID = id
        if id != "netease",
           AudioActivity.shared.current?.bundleID != id,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            app.activate(options: [.activateIgnoringOtherApps])
        }
        recompute()
    }

    /// 外部来源：有窗口标题就显示标题（视频名 / 网页标题），否则退回应用名。
    private func applyActivity(_ source: AudioActivity.Source) {
        placeholderWork?.cancel()
        placeholderWork = nil
        let appName = source.name
        let contentTitle = (source.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = contentTitle.isEmpty ? appName : contentTitle
        let artist = contentTitle.isEmpty ? "正在播放声音" : appName
        // 占位态（已切换 · 播放后显示内容）rate 是 0，不能当成已经显示出内容
        if !usingNetease, nowPlaying.rate > 0, nowPlaying.appName == appName,
           nowPlaying.title == title, nowPlaying.artwork != nil { return }
        var next = NowPlaying()
        next.title = title
        next.artist = artist
        next.appName = appName
        next.artwork = source.icon
        next.rate = 1
        usingNetease = false
        currentSourceID = source.bundleID
        baseElapsed = 0
        baseStamp = Date()
        nowPlaying = next
        updateAccent(source.icon)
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
        usingNetease = true
        currentSourceID = "netease"
        baseElapsed = state.elapsed
        baseStamp = Date()
        var next = nowPlaying
        if next.title != state.title || next.artist != state.artist || next.duration != state.duration {
            next = NowPlaying()
        }
        next.title = state.title
        next.artist = state.artist
        next.duration = state.duration
        next.elapsed = state.elapsed
        next.rate = state.playing ? 1 : 0
        next.artwork = netease.cover
        nowPlaying = next
        updateAccent(netease.cover)
    }

    /// 封面换了就重新取主色。
    private func updateAccent(_ image: NSImage?) {
        guard image !== lastAccentSource else { return }
        lastAccentSource = image
        guard let image, let color = MediaController.dominantColor(of: image) else {
            accent = MediaController.defaultAccent
            return
        }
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
        // 灰封面上取不到有意义的色相，退回默认蓝。
        guard saturation > 0.12 else { return nil }

        // 饱和度、亮度都收在能当强调色使用的区间里；太暗的颜色提亮，
        // 仍达不到黑底 3:1 对比度就交给调用方回退默认色。
        let tunedSaturation = min(0.80, max(0.45, saturation * 1.15))
        let tunedBrightness = min(0.95, max(0.65, brightness))
        let candidate = NSColor(
            calibratedHue: hue,
            saturation: tunedSaturation,
            brightness: tunedBrightness,
            alpha: 1
        )
        if Self.luminance(candidate) >= 0.10 { return candidate }

        let brighter = NSColor(
            calibratedHue: hue,
            saturation: tunedSaturation,
            brightness: 0.95,
            alpha: 1
        )
        return Self.luminance(brighter) >= 0.10 ? brighter : nil
    }

    /// 相对黑底的亮度。WCAG 对比度 3:1 对应 L >= 0.10。
    private static func luminance(_ color: NSColor) -> Double {
        guard let srgb = color.usingColorSpace(.sRGB) else { return 0 }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        srgb.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func linear(_ value: CGFloat) -> Double {
            let v = Double(value)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func refresh() {
        guard !usingNetease, !nowPlaying.isExternal else { return }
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
        if abs(elapsed - nowPlaying.elapsed) > 0.3 {
            nowPlaying.elapsed = nowPlaying.duration > 0 ? min(elapsed, nowPlaying.duration) : elapsed
        }
    }

    // MARK: - 控制

    func togglePlayPause() {
        if usingNetease {
            netease.togglePlayPause()
            nowPlaying.rate = nowPlaying.rate > 0 ? 0 : 1
            baseStamp = Date()
            return
        }
        bridge.send(.togglePlayPause)
        nowPlaying.rate = nowPlaying.rate > 0 ? 0 : 1
        baseStamp = Date()
        scheduleRefresh()
    }

    func next() {
        if usingNetease { netease.next(); return }
        bridge.send(.nextTrack)
        scheduleRefresh(delay: 0.5)
    }

    func previous() {
        if usingNetease { netease.previous(); return }
        bridge.send(.previousTrack)
        scheduleRefresh(delay: 0.5)
    }

    func seek(to seconds: Double) {
        if nowPlaying.isExternal { return }
        nowPlaying.elapsed = seconds
        baseElapsed = seconds
        baseStamp = Date()
        if usingNetease {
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