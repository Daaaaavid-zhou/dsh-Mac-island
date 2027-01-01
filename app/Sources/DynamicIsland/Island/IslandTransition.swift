import AppKit
import Combine
import QuartzCore

/// 展开 / 收起共用的单条进度时间轴。
///
/// 窗口 frame、Hero 中封面与音波的位置、展开内容的淡入、下方胶囊的位移，全部由同一条
/// `progress` 驱动，不再让 NSAnimationContext 和 SwiftUI 各跑一套时钟；动画中途反向时，
/// 从当前帧与当前进度接着走，不会跳帧或重启。
final class IslandTransitionDriver: NSObject, ObservableObject {
    @Published private(set) var progress: CGFloat = 0
    private(set) var isRunning = false

    var onFrame: ((CGRect) -> Void)?
    var onProgress: ((CGFloat) -> Void)?
    var onFinish: (() -> Void)?

    private var link: CADisplayLink?
    private var fallbackTimer: Timer?
    private var startTime: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0.001
    private var fromFrame: CGRect = .zero
    private var toFrame: CGRect = .zero
    private var fromProgress: CGFloat = 0
    private var toProgress: CGFloat = 0
    private var lastLogTime: CFTimeInterval = 0
    private let logEnabled = ProcessInfo.processInfo.environment["ISLAND_MOTION_LOG"] == "1"
    // LOG=2：逐 tick 记录回调间隔与 onFrame/onProgress 主线程耗时，动画结束后写到 /tmp。
    private let rawLogEnabled = ProcessInfo.processInfo.environment["ISLAND_MOTION_LOG"] == "2"
    private var rawLog: [String] = []
    private var lastTickTime: CFTimeInterval = 0
    /// 动画期间阻止 App Nap / 系统降频：岛是 accessory 应用，失焦时系统会把
    /// display link 的回调压到 20–30Hz，肉眼就是中段掉帧。
    private var activity: NSObjectProtocol?

    private func beginActivity() {
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical],
            reason: "island expansion animation"
        )
    }

    private func endActivity() {
        guard let activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
    }

    // 与旧动画相同的 easeOut 曲线（0.33, 0, 0.2, 1）。
    private static let cx1 = 0.33
    private static let cx2 = 0.2
    private static let cy1 = 0.0
    private static let cy2 = 1.0

    deinit {
        link?.invalidate()
        fallbackTimer?.invalidate()
        endActivity()
    }

    /// 从当前帧 / 当前进度出发，跑向目标帧 / 目标进度。时长按剩余距离缩放，
    /// 中途反向时不会先跑完一小段再折返。
    func start(fromFrame: CGRect, fromProgress: CGFloat, toFrame: CGRect, toProgress: CGFloat, duration: CFTimeInterval) {
        self.fromFrame = fromFrame
        self.toFrame = toFrame
        self.fromProgress = fromProgress
        self.toProgress = toProgress
        // 减弱动态效果：保留几何与内容的最终状态，取消展示型补间。
        if LiquidGlassAccessibility.reduceMotion {
            stopLink()
            progress = toProgress
            onFrame?(toFrame)
            onProgress?(toProgress)
            let finish = onFinish
            clearCallbacks()
            finish?()
            return
        }
        let remaining = abs(toProgress - fromProgress)
        self.duration = max(0.07, duration * max(0.18, Double(remaining)))
        startTime = CACurrentMediaTime()
        progress = fromProgress
        isRunning = true
        beginActivity()
        onFrame?(fromFrame)
        onProgress?(fromProgress)
        if link == nil && fallbackTimer == nil {
            let forceTimer = ProcessInfo.processInfo.environment["ISLAND_MOTION_TIMER"] == "1"
            // macOS 14 起 CADisplayLink 只能从 NSScreen / NSView / NSWindow 取，不能直接 init。
            if !forceTimer,
               let screenLink = NSScreen.main?.displayLink(target: self, selector: #selector(step(_:))) {
                screenLink.add(to: .main, forMode: .common)
                self.link = screenLink
            } else {
                let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                    self?.tick()
                }
                RunLoop.main.add(timer, forMode: .common)
                fallbackTimer = timer
            }
        }
        appendLog("start p=\(fromProgress) -> \(toProgress) frame=\(fromFrame) -> \(toFrame) dur=\(String(format: "%.2f", self.duration))")
        if rawLogEnabled {
            rawLog.removeAll()
            rawLog.append("start p=\(fromProgress) dur=\(String(format: "%.3f", self.duration)) frame=\(fromFrame)")
            lastTickTime = 0
        }
    }

    /// 立即结束当前动画并停在目标状态，供其它 frame 动画（notice / 内容高度变化）开始前收口。
    func finishImmediately() {
        guard isRunning else { return }
        stopLink()
        progress = toProgress
        onFrame?(toFrame)
        onProgress?(toProgress)
        let finish = onFinish
        clearCallbacks()
        finish?()
    }

    /// 直接落到指定状态，不触发 onFinish（屏幕 / 空间切换时用）。
    func snap(to frame: CGRect, progress: CGFloat) {
        stopLink()
        self.progress = progress
        onFrame?(frame)
        onProgress?(progress)
        clearCallbacks()
    }

    func cancel() {
        stopLink()
        clearCallbacks()
    }

    @objc private func step(_ sender: Any) {
        tick()
    }

    private func tick() {
        let tickStart = CACurrentMediaTime()
        let tickDelta = lastTickTime > 0 ? (tickStart - lastTickTime) * 1000 : 0
        lastTickTime = tickStart
        let elapsed = CACurrentMediaTime() - startTime
        let linear = duration > 0 ? min(1, max(0, elapsed / duration)) : 1
        let eased = Self.ease(Double(linear))
        let frame = Self.lerp(fromFrame, toFrame, eased)
        let p = fromProgress + (toProgress - fromProgress) * CGFloat(eased)
        progress = p
        let frameStart = CACurrentMediaTime()
        onFrame?(frame)
        let frameWork = (CACurrentMediaTime() - frameStart) * 1000
        let progressStart = CACurrentMediaTime()
        onProgress?(p)
        let progressWork = (CACurrentMediaTime() - progressStart) * 1000
        if rawLogEnabled {
            let work = (CACurrentMediaTime() - tickStart) * 1000
            rawLog.append(String(format: "t=%.4f dt=%.2f fw=%.2f pw=%.2f work=%.2f p=%.4f frame=%.1f,%.1f %.1fx%.1f",
                                 elapsed, tickDelta, frameWork, progressWork, work, p, frame.minX, frame.minY, frame.width, frame.height))
        }
        if logEnabled, CACurrentMediaTime() - lastLogTime > 1.0 / 30.0 {
            lastLogTime = CACurrentMediaTime()
            appendLog("p=\(String(format: "%.4f", Double(p))) frame=\(frame.minX),\(frame.minY) \(frame.width)x\(frame.height)")
        }
        if linear >= 1 {
            finish()
        }
    }

    private func finish() {
        stopLink()
        progress = toProgress
        onFrame?(toFrame)
        onProgress?(toProgress)
        let finish = onFinish
        clearCallbacks()
        appendLog("finish p=\(toProgress)")
        finish?()
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        isRunning = false
        endActivity()
        flushRawLog()
    }

    private func flushRawLog() {
        guard rawLogEnabled, !rawLog.isEmpty else { return }
        let text = rawLog.joined(separator: "\n") + "\n"
        rawLog.removeAll()
        let url = URL(fileURLWithPath: "/tmp/island_motion_raw.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }

    private func clearCallbacks() {
        onFrame = nil
        onProgress = nil
        onFinish = nil
    }

    private func appendLog(_ text: String) {
        guard logEnabled else { return }
        let stamp = String(format: "%.4f ", CACurrentMediaTime())
        let line = stamp + text + "\n"
        let url = URL(fileURLWithPath: "/tmp/island_motion.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    // MARK: - 缓动与插值

    private static func ease(_ x: Double) -> Double {
        var low = 0.0
        var high = 1.0
        for _ in 0..<20 {
            let mid = (low + high) / 2
            if bezierX(mid) < x { low = mid } else { high = mid }
        }
        return bezierY((low + high) / 2)
    }

    private static func bezierX(_ u: Double) -> Double { bezier(u, cx1, cx2) }
    private static func bezierY(_ u: Double) -> Double { bezier(u, cy1, cy2) }

    private static func bezier(_ u: Double, _ a: Double, _ b: Double) -> Double {
        let mu = 1 - u
        return 3 * mu * mu * u * a + 3 * mu * u * u * b + u * u * u
    }

    private static func lerp(_ from: CGRect, _ to: CGRect, _ t: Double) -> CGRect {
        let f = CGFloat(t)
        return CGRect(
            x: from.minX + (to.minX - from.minX) * f,
            y: from.minY + (to.minY - from.minY) * f,
            width: from.width + (to.width - from.width) * f,
            height: from.height + (to.height - from.height) * f
        )
    }
}
