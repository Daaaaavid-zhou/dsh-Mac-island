import AppKit
import ApplicationServices

/// “美化菜单栏”快捷入口。
///
/// 系统菜单栏控制没有公开的定位接口，这里通过辅助功能只读地找到每个应用对应的开关；
/// 已安装音乐软件的整行由一层不接收鼠标事件的灰色脉冲轻轻照亮，不修改任何系统设置。
@MainActor
final class MenuBarBeautifier {
    static let shared = MenuBarBeautifier()

    private static let settingsBundleID = "com.apple.systempreferences"
    private static let menuBarSettingsURL = "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension"
    /// 常见的音乐软件在“菜单栏控制”里使用的名字；只匹配实际出现在列表中的行。
    private static let musicNames: Set<String> = [
        "QQ音乐", "网易云音乐", "酷狗音乐", "汽水音乐", "音乐", "Music", "Spotify"
    ]

    private var isRunning = false
    private let overlay = MenuBarHighlightOverlay()

    private init() {}

    /// 打开“系统设置 → 菜单栏”，展开“菜单栏控制”，再依次提示可见的音乐软件开关。
    func openAndHighlight() {
        guard !isRunning else { return }
        isRunning = true
        Task { [weak self] in
            await self?.run()
            self?.isRunning = false
        }
    }

    private func run() async {
        guard let url = URL(string: Self.menuBarSettingsURL) else { return }
        overlay.hide()
        NSWorkspace.shared.open(url)

        let launchDeadline = Date().addingTimeInterval(5)
        var settings: NSRunningApplication?
        while Date() < launchDeadline {
            settings = NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsBundleID).first
            if settings != nil { break }
            await pause(milliseconds: 100)
        }
        guard let settings else { return }
        settings.activate(options: [.activateAllWindows])

        // 等“菜单栏”页面就绪。若“菜单栏控制”面板已经开着，直接重新定位即可。
        var axApp: AXUIElement?
        var snapshot: AXSheetSnapshot?
        let pageDeadline = Date().addingTimeInterval(3.5)
        while Date() < pageDeadline {
            let app = AXUIElementCreateApplication(settings.processIdentifier)
            if let current = Self.sheetSnapshot(in: app) {
                axApp = app
                snapshot = current
                break
            }
            if let button = Self.findButton(in: app, containingAny: ["菜单栏控制", "Menu Bar Controls"]) {
                AXUIElementPerformAction(button, kAXPressAction as CFString)
                axApp = app
                break
            }
            await pause(milliseconds: 120)
        }

        if snapshot == nil, let app = axApp {
            let sheetDeadline = Date().addingTimeInterval(2.5)
            while Date() < sheetDeadline {
                if let current = Self.sheetSnapshot(in: app) {
                    snapshot = current
                    break
                }
                await pause(milliseconds: 100)
            }
        }
        guard let app = axApp, snapshot != nil else { return }

        // 从列表顶部开始，先提示列表开头能看到的音乐软件。
        if let first = Self.sheetSnapshot(in: app) {
            Self.setScroll(first, to: 0)
        }
        await pause(milliseconds: 240)

        // 系统滚动条只暴露 0…1，AX 行坐标又是异步刷新的。提示层显示前先量出
        // 顶、底两端的真实位置，之后每一帧用同一缓动进度预测开关位置；两者
        // 都是线性位移，比逐帧跨进程读 AX 更跟手，也不会出现圆环慢一行。
        guard let top = Self.sheetSnapshot(in: app) else { return }
        Self.setScroll(top, to: 0.505)
        await pause(milliseconds: 220)
        guard let bottom = Self.sheetSnapshot(in: app) else { return }
        Self.setScroll(bottom, to: 0)
        await pause(milliseconds: 220)
        guard let ready = Self.sheetSnapshot(in: app),
              let travel = Self.scrollTravel(from: ready, to: bottom)
        else { return }
        overlay.show()
        let started = Date()
        var movedToQQMusic = false

        while Date().timeIntervalSince(started) < 9 {
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.settingsBundleID else { break }
            if !movedToQQMusic, Date().timeIntervalSince(started) >= 1.8 {
                // 每一帧把同一个缓动进度同时写给系统滚动条和透明提示层。
                await smoothScroll(app: app, travel: travel, to: 0.505, duration: 1.05)
                movedToQQMusic = true
                continue
            }
            guard let current = Self.sheetSnapshot(in: app) else { break }
            updateOverlay(from: current)
            await pause(milliseconds: 50)
        }
        overlay.hide()
    }

    /// 系统滚动条用 AX 只能设离散值。按 60Hz 缓动写入，避免整页瞬间跳动。
    private func smoothScroll(
        app: AXUIElement,
        travel: ScrollTravel,
        to target: Double,
        duration: Double
    ) async {
        let start = min(1, max(0, travel.snapshot.scrollValue))
        let delta = target - start
        let clock = Date()
        while true {
            // 以真实经过时间推进，AX 读取偶发变慢时也不会把整段滚动拖成数秒。
            let elapsed = Date().timeIntervalSince(clock)
            let t = min(1, elapsed / duration)
            // smoothstep：起步和收尾都减速，滚动中途自然加速。
            let eased = t * t * (3 - 2 * t)
            Self.setScroll(travel.snapshot, to: start + delta * eased)
            let dy = travel.displacement * eased
            let moving = travel.initialRows.mapValues { rect in
                CGRect(x: rect.minX, y: rect.minY - dy, width: rect.width, height: rect.height)
            }
            overlay.update(
                targetRects: moving,
                viewport: travel.viewport,
                screenHeight: Self.primaryScreenHeight
            )
            if t >= 1 { break }
            await pause(milliseconds: 14)
        }
        // 等系统把最后一帧排好，再用 AX 的真实坐标校准一次。
        await pause(milliseconds: 70)
        if let current = Self.sheetSnapshot(in: app) {
            Self.setScroll(current, to: target)
            updateOverlay(from: current)
        }
    }

    private func updateOverlay(from snapshot: AXSheetSnapshot) {
        var targets: [String: CGRect] = [:]
        for row in snapshot.rows
        where Self.musicNames.contains(row.label) && snapshot.viewport.intersects(row.bounds) {
            targets[row.label] = row.bounds
        }
        let viewport = snapshot.viewport
        overlay.update(targetRects: targets, viewport: viewport, screenHeight: Self.primaryScreenHeight)
    }

    private func pause(milliseconds: UInt64) async {
        try? await Task.sleep(nanoseconds: milliseconds * 1_000_000)
    }

    // MARK: - Accessibility

    private struct ToggleRow {
        let label: String
        let bounds: CGRect
    }

    private struct AXSheetSnapshot {
        let scrollArea: AXUIElement
        let scrollBar: AXUIElement?
        let scrollValue: Double
        let viewport: CGRect
        let rows: [ToggleRow]
    }

    private struct ScrollTravel {
        let snapshot: AXSheetSnapshot
        let viewport: CGRect
        let displacement: CGFloat
        /// 滚动前各目标开关的位置；底端才进入视口的行按总位移反推。
        let initialRows: [String: CGRect]
    }

    private static func scrollTravel(from top: AXSheetSnapshot, to bottom: AXSheetSnapshot) -> ScrollTravel? {
        let topByLabel = Dictionary(top.rows.map { ($0.label, $0.bounds) }, uniquingKeysWith: { first, _ in first })
        let bottomByLabel = Dictionary(bottom.rows.map { ($0.label, $0.bounds) }, uniquingKeysWith: { first, _ in first })
        guard let common = topByLabel.keys.first(where: { bottomByLabel[$0] != nil }),
              let topRect = topByLabel[common],
              let bottomRect = bottomByLabel[common]
        else { return nil }
        let displacement = topRect.minY - bottomRect.minY
        guard displacement > 20 else { return nil }
        var initial: [String: CGRect] = [:]
        for (label, rect) in bottomByLabel where musicNames.contains(label) {
            initial[label] = topByLabel[label] ?? rect.offsetBy(dx: 0, dy: displacement)
        }
        return ScrollTravel(
            snapshot: top,
            viewport: top.viewport,
            displacement: displacement,
            initialRows: initial
        )
    }

    private static var primaryScreenHeight: CGFloat {
        NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens.first?.frame.height ?? 0
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func role(_ element: AXUIElement) -> String {
        (attribute(element, kAXRoleAttribute as String) as? String) ?? ""
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute as String) as? [AXUIElement]) ?? []
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let positionRef = attribute(element, kAXPositionAttribute as String),
              let sizeRef = attribute(element, kAXSizeAttribute as String),
              CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID()
        else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionRef as! AXValue, .cgPoint, &position)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        return CGRect(origin: position, size: size)
    }

    private static func find(_ element: AXUIElement, depth: Int = 0, where match: (AXUIElement) -> AXUIElement?) -> AXUIElement? {
        if depth > 14 { return nil }
        if let result = match(element) { return result }
        for child in children(element) {
            if let result = find(child, depth: depth + 1, where: match) { return result }
        }
        return nil
    }

    private static func findButton(in app: AXUIElement, containingAny needles: [String]) -> AXUIElement? {
        return find(app) { element in
            guard role(element) == kAXButtonRole as String else { return nil }
            let title = (attribute(element, kAXTitleAttribute as String) as? String) ?? ""
            let description = (attribute(element, kAXDescriptionAttribute as String) as? String) ?? ""
            let value = (attribute(element, kAXValueAttribute as String) as? String) ?? ""
            let text = title + " " + description + " " + value
            return needles.contains(where: { text.contains($0) }) ? element : nil
        }
    }

    private static func sheetSnapshot(in app: AXUIElement) -> AXSheetSnapshot? {
        guard let sheet = find(app, where: { role($0) == "AXSheet" ? $0 : nil }) else { return nil }
        guard let scrollArea = find(sheet, where: { role($0) == kAXScrollAreaRole as String ? $0 : nil }),
              let viewport = frame(scrollArea), viewport.height > 80
        else { return nil }
        let scrollBar = find(scrollArea, where: { role($0) == kAXScrollBarRole as String ? $0 : nil })
        var rows: [ToggleRow] = []
        var pendingLabel: String?

        func visit(_ element: AXUIElement, depth: Int) {
            if depth > 8 { return }
            let elementRole = role(element)
            if elementRole == kAXStaticTextRole as String {
                if let raw = attribute(element, kAXValueAttribute as String) as? String {
                    let label = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !label.isEmpty, label.count <= 40 { pendingLabel = label }
                }
            } else if elementRole == kAXCheckBoxRole as String, let label = pendingLabel,
                      let bounds = frame(element) {
                rows.append(ToggleRow(label: label, bounds: bounds))
                pendingLabel = nil
            }
            for child in children(element) { visit(child, depth: depth + 1) }
        }
        for child in children(scrollArea) { visit(child, depth: 0) }
        let rawScroll = scrollBar.flatMap { attribute($0, kAXValueAttribute as String) } as? NSNumber
        return AXSheetSnapshot(
            scrollArea: scrollArea,
            scrollBar: scrollBar,
            scrollValue: rawScroll?.doubleValue ?? 0,
            viewport: viewport,
            rows: rows
        )
    }

    private static func setScroll(_ snapshot: AXSheetSnapshot, to value: Double) {
        guard let bar = snapshot.scrollBar else { return }
        _ = AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: value))
    }
}

/// 只负责在音乐软件所在行上叠加柔和的灰色脉冲，不参与点击或键盘焦点。
private final class MenuBarHighlightOverlay {
    private let panel: NSPanel
    private let highlightView: MenuBarHighlightView
    private var timer: Timer?
    private var phase: CGFloat = 0
    private var lastTick: CFTimeInterval = 0

    init() {
        highlightView = MenuBarHighlightView(frame: .zero)
        panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        panel.contentView = highlightView
        panel.isReleasedWhenClosed = false
    }

    func show() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first else { return }
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
        timer?.invalidate()
        highlightView.resetMotion()
        phase = 0
        lastTick = CACurrentMediaTime()
        let newTimer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(1.0 / 30.0, max(1.0 / 240.0, now - lastTick)))
        lastTick = now
        phase += 10 * dt
        highlightView.phase = phase
        highlightView.step(dt: dt)
        highlightView.needsDisplay = true
    }

    func update(targetRects: [String: CGRect], viewport: CGRect, screenHeight: CGFloat) {
        let converted = targetRects.mapValues { rect in
            CGRect(x: rect.minX, y: screenHeight - rect.maxY, width: rect.width, height: rect.height)
        }
        let convertedViewport = CGRect(
            x: viewport.minX,
            y: screenHeight - viewport.maxY,
            width: viewport.width,
            height: viewport.height
        )
        highlightView.setTargets(converted, viewport: convertedViewport)
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        highlightView.resetMotion()
        panel.orderOut(nil)
    }
}

private final class MenuBarHighlightView: NSView {
    var phase: CGFloat = 0
    private var targetRects: [String: CGRect] = [:]
    private var displayRects: [String: CGRect] = [:]
    private var alphas: [String: CGFloat] = [:]
    private var viewportRect: CGRect?

    override var isOpaque: Bool { false }

    func resetMotion() {
        targetRects = [:]
        displayRects = [:]
        alphas = [:]
        viewportRect = nil
    }

    func setTargets(_ targets: [String: CGRect], viewport: CGRect) {
        // 新进入视口的行从当前真实位置淡入；已存在的行保留显示位置并追向新目标。
        for (label, rect) in targets where displayRects[label] == nil {
            displayRects[label] = rect
            alphas[label] = 0
        }
        targetRects = targets
        viewportRect = viewport
    }

    /// 对校准后的开关矩形做指数插值，60Hz 重绘让灰色行提示贴着系统列表平滑移动。
    func step(dt: CGFloat) {
        let follow = 1 - exp(-dt / 0.012)
        let fade = dt / 0.14
        for (label, target) in targetRects {
            let current = displayRects[label] ?? target
            displayRects[label] = CGRect(
                x: current.minX + (target.minX - current.minX) * follow,
                y: current.minY + (target.minY - current.minY) * follow,
                width: current.width + (target.width - current.width) * follow,
                height: current.height + (target.height - current.height) * follow
            )
            alphas[label] = min(1, (alphas[label] ?? 0) + fade)
        }
        for label in Array(displayRects.keys) where targetRects[label] == nil {
            let remaining = max(0, (alphas[label] ?? 1) - fade)
            if remaining <= 0 {
                displayRects.removeValue(forKey: label)
                alphas.removeValue(forKey: label)
            } else {
                alphas[label] = remaining
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()
        guard !displayRects.isEmpty else { return }
        let pulse = (sin(phase) + 1) / 2
        let gray = NSColor(srgbRed: 0.42, green: 0.43, blue: 0.46, alpha: 1)
        NSGraphicsContext.saveGraphicsState()
        if let viewportRect {
            NSBezierPath(rect: bounds.intersection(viewportRect)).addClip()
        }
        for (label, toggle) in displayRects.sorted(by: { $0.key < $1.key }) {
            let opacity = alphas[label] ?? 1
            guard opacity > 0 else { continue }
            // 系统列表的一行约 43pt 高；以开关中心定位整行，保留左右圆角与行间细缝。
            let viewport = viewportRect ?? bounds
            let row = CGRect(
                x: viewport.minX + 1,
                y: toggle.midY - 21.5,
                width: max(0, viewport.width - 2),
                height: 42
            )
            let path = NSBezierPath(roundedRect: row, xRadius: 10.5, yRadius: 10.5)
            gray.withAlphaComponent((0.055 + 0.19 * pulse) * opacity).setFill()
            path.fill()
            gray.withAlphaComponent((0.12 + 0.15 * pulse) * opacity).setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
