import AppKit
import Combine

/// 统一数据源：优先网易云（CDP），其次 MediaRemote，最后 Demo。
@MainActor
final class MediaController: ObservableObject {
    static let shared = MediaController()

    @Published private(set) var nowPlaying = NowPlaying()
    @Published private(set) var available: Bool = false
    /// 从封面里抽出来的主色，给收起态的音波用。
    @Published private(set) var accent: NSColor = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1)

    private let bridge = MediaRemoteBridge.shared
    private let netease = NeteaseBridge.shared
    private var pollTimer: Timer?
    private var displayTimer: Timer?
    private var baseElapsed: Double = 0
    private var baseStamp = Date()
    private var observers: [NSObjectProtocol] = []
    private var neteaseSub: AnyCancellable?
    private var coverSub: AnyCancellable?
    private var usingNetease = false
    private var lastAccentSource: NSImage?

    private init() {}

    func start() {
        available = bridge.isAvailable

        // ISLAND_DEMO=1：不依赖任何真实数据源
        if Demo.enabled {
            nowPlaying = Demo.track()
            baseElapsed = nowPlaying.elapsed
            baseStamp = Date()
            displayTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            return
        }

        netease.start()
        neteaseSub = netease.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                guard let self, self.netease.connected else { return }
                self.applyNetease(state)
            }

        coverSub = netease.$cover
            .receive(on: RunLoop.main)
            .sink { [weak self] image in
                guard let self, self.usingNetease else { return }
                if self.nowPlaying.artwork != image { self.nowPlaying.artwork = image }
                self.updateAccent(image)
            }

        let center = NotificationCenter.default
        for name in [MediaRemoteBridge.Event.infoDidChange,
                     MediaRemoteBridge.Event.playingDidChange,
                     MediaRemoteBridge.Event.applicationDidChange] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            observers.append(token)
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        displayTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        refresh()
    }

    // MARK: - 数据落地

    private func applyNetease(_ state: NeteaseState) {
        guard state.hasTrack else {
            if usingNetease {
                usingNetease = false
                baseElapsed = 0
                nowPlaying = NowPlaying()
            }
            return
        }
        usingNetease = true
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
        guard let image, let color = MediaController.dominantColor(of: image) else { return }
        accent = color
    }

    /// 取封面主色：按饱和度加权平均，再把亮度拉回黑底上看得见的区间。
    static func dominantColor(of image: NSImage) -> NSColor? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let width = rep.pixelsWide, height = rep.pixelsHigh
        guard width > 0, height > 0 else { return nil }
        let stepX = max(1, width / 28), stepY = max(1, height / 28)
        var r = 0.0, g = 0.0, b = 0.0, weightSum = 0.0
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                defer { x += stepX }
                guard let raw = rep.colorAt(x: x, y: y),
                      let c = raw.usingColorSpace(.deviceRGB) else { continue }
                let rr = Double(c.redComponent)
                let gg = Double(c.greenComponent)
                let bb = Double(c.blueComponent)
                let hi = max(rr, max(gg, bb))
                let lo = min(rr, min(gg, bb))
                let sat = hi <= 0 ? 0 : (hi - lo) / hi
                let weight = (0.2 + sat) * (0.15 + hi * 0.85)
                r += rr * weight; g += gg * weight; b += bb * weight; weightSum += weight
            }
            y += stepY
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
        guard !usingNetease else { return }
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
        guard nowPlaying.hasTrack, nowPlaying.rate > 0.01 else { return }
        let elapsed = baseElapsed + Date().timeIntervalSince(baseStamp) * nowPlaying.rate
        if abs(elapsed - nowPlaying.elapsed) > 0.3 {
            nowPlaying.elapsed = min(elapsed, max(nowPlaying.duration, elapsed))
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