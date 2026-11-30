import AppKit
import SwiftUI
import QuartzCore

@MainActor
final class IslandWindowController {
    private let panel: IslandPanel
    private let model = IslandViewModel()
    private let media = MediaController.shared
    private let lyrics = LyricsEngine.shared

    private let container = DropContainerView(frame: .zero)
    private let calendar = CalendarService.shared
    private var hoverTimer: Timer?
    private var pinned = Demo.enabled

    private var collapseWork: DispatchWorkItem?
    private var expandWork: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    private var lastPointer = NSPoint(x: -1, y: -1)

    init() {
        let screen = ScreenGeometry.targetScreen()
        let frame = ScreenGeometry.collapsedFrame(
            screen: screen,
            extraWidth: IslandMetrics.collapsedExtraWidth
        )
        panel = IslandPanel(contentRect: frame)
        model.topInset = ScreenGeometry.barHeight(screen)
        model.notchWidth = ScreenGeometry.notchWidth(screen) ?? 0

        let root = IslandRootView(media: media, lyrics: lyrics, model: model, onAirdrop: {
            Task { @MainActor in self.pickFilesAndAirDrop() }
        })
        let host = NSHostingView(rootView: root)
        host.autoresizingMask = [.width, .height]

        // 用普通 NSView 兜住 hosting view：否则 NSHostingView 会按内容尺寸反向改窗口大小
        container.frame = NSRect(origin: .zero, size: frame.size)
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        container.layer?.cornerCurve = .continuous
        container.layer?.cornerRadius = IslandMetrics.collapsedCorner
        // 上沿贴屏幕顶不圆角，只圆下面两个角（CALayer 是左下原点，MinY 才是下边）
        container.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        container.layer?.masksToBounds = true
        host.frame = container.bounds
        container.addSubview(host)

        container.onEnter = { [weak self] count in
            guard let self else { return }
            self.model.dropCount = count
            self.model.dropActive = true
            self.collapseWork?.cancel()
            self.collapseWork = nil
            self.setExpanded(true)
        }
        container.onExit = { [weak self] in
            // 窗口在拖入时被撑大，系统会误发 draggingExited；延后确认指针真的离开了再撤遮罩
            guard let self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                if !self.panel.frame.contains(NSEvent.mouseLocation) {
                    self.model.dropActive = false
                }
            }
        }
        container.onDrop = { [weak self] urls in
            guard let self else { return }
            self.model.dropActive = false
            self.sendViaAirDrop(urls)
        }
        panel.contentView = container
        panel.setFrame(frame, display: false)
        IslandWindowController.shared = self
    }

    func show() {
        media.start()
        lyrics.bind(to: media)
        calendar.start()

        // 任何会话从「运行中」变成「空闲」，就在刘海下面弹一条提示
        HarnessService.shared.onTaskFinished = { task in
            TaskToastController.shared.show(title: task.title)
        }
        HarnessService.shared.start()

        panel.orderFrontRegardless()

        // 用鼠标坐标轮询判断进出，比 SwiftUI 的 onHover 稳：窗口改尺寸时不会误判离开。
        // 25Hz 足够跟上手速，指针没动时直接跳过。
        let hover = Timer(timeInterval: 1.0 / 25.0, repeats: true) { _ in
            MainActor.assumeIsolated { IslandWindowController.shared?.pollPointer() }
        }
        hover.tolerance = 0.02
        RunLoop.main.add(hover, forMode: .common)
        hoverTimer = hover

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { IslandWindowController.shared?.screenChanged() }
        }

        // 调试：ISLAND_AIRDROP_TEST=/path 启动后直接唤起 AirDrop 面板，便于验证分享链路
        if let path = ProcessInfo.processInfo.environment["ISLAND_AIRDROP_TEST"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.sendViaAirDrop([URL(fileURLWithPath: path)])
            }
        }

        // 调试：ISLAND_DROP_DEMO=1 直接进入拖拽遮罩态，便于截图验证
        if ProcessInfo.processInfo.environment["ISLAND_DROP_DEMO"] == "1" {
            model.dropCount = 1
            model.dropActive = true
            setExpanded(true)
        }

        if Demo.enabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.setExpanded(true)
            }
        }

        // 调试：ISLAND_TOAST_TEST=1 弹一条假的任务完成提示，便于截图验证
        if ProcessInfo.processInfo.environment["ISLAND_TOAST_TEST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                MainActor.assumeIsolated {
                    TaskToastController.shared.show(title: "把播放源选择器接入 DSH 任务面板")
                }
            }
        }

        // 调试：ISLAND_SECTION=media|calendar|weather 直接展开到指定板块并钉住，
        // 因为这台机器上合成鼠标会被真实鼠标抢走，不能靠 /tmp/click 点导航。
        if let raw = ProcessInfo.processInfo.environment["ISLAND_SECTION"],
           let forced = IslandSection(rawValue: raw) {
            pinned = true
            model.section = forced
            DebugLog.line("forced section=\(forced.rawValue)")
            if forced == .weather { WeatherService.shared.start() }
            if forced == .tasks { HarnessService.shared.start() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.setExpanded(true)
            }
            // 调试：ISLAND_PICKER=1 时展开后直接打开播放源选择器，便于截图
            if ProcessInfo.processInfo.environment["ISLAND_PICKER"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                    self?.model.sourcePickerOpen = true
                }
            }
        }
    }

    // MARK: - 进出判断

    static weak var shared: IslandWindowController?

    /// 给任务完成提示定位用：岛现在是不是展开的
    var isExpanded: Bool { model.expanded }
    var panelFrame: CGRect { panel.frame }

    private func pollPointer() {
        guard !pinned else { return }
        let mouse = NSEvent.mouseLocation
        // 指针没动、也没有待执行的进出动作时直接返回，省掉每秒 25 次的矩形命中。
        if mouse == lastPointer, expandWork == nil, collapseWork == nil { return }
        lastPointer = mouse
        // 展开时用的是展开后的矩形，所以离开展开区域才收起，天然有滞回。
        // 进出都加一点确认时间：扫过边缘不会触发，也不会来回抖。
        let inside = panel.frame.contains(mouse)
        if inside {
            collapseWork?.cancel()
            collapseWork = nil
            guard !model.expanded, expandWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.expandWork = nil
                guard let self else { return }
                DebugLog.line("hover confirm in mouse=\(NSEvent.mouseLocation) frame=\(self.panel.frame)")
                guard self.panel.frame.contains(NSEvent.mouseLocation) else { return }
                self.setExpanded(true)
            }
            expandWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
        } else {
            expandWork?.cancel()
            expandWork = nil
            guard model.expanded, collapseWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                DebugLog.line("hover out mouse=\(NSEvent.mouseLocation) frame=\(self.panel.frame)")
                self.collapseWork = nil
                self.setExpanded(false)
            }
            collapseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }
    }

    private func setExpanded(_ expanded: Bool) {
        guard model.expanded != expanded else { return }
        DebugLog.line("setExpanded \(expanded) section=\(model.section.rawValue)")
        model.expanded = expanded
        media.setActive(expanded)
        // 收起时把播放源选择器也收掉，下次展开还是干净的单曲视图
        if !expanded { model.sourcePickerOpen = false }
        let screen = ScreenGeometry.targetScreen()
        let target = expanded
            ? ScreenGeometry.expandedFrame(
                screen: screen,
                width: IslandMetrics.expandedWidth,
                height: IslandMetrics.expandedHeight + model.topInset
            )
            : ScreenGeometry.collapsedFrame(
                screen: screen,
                extraWidth: IslandMetrics.collapsedExtraWidth
            )

        // 展开慢一点、收得快一点；曲线做成网站那种先快后慢的缓出
        // 贴近苹果那套：展开略长一点、收起更快，都是先快后缓的缓出
        let duration: TimeInterval = expanded ? 0.36 : 0.24
        // 平滑缓出：起步不抢、尾巴拉长，尺寸变化看起来是"展开"而不是"弹出"
        let curve = CAMediaTimingFunction(controlPoints: 0.33, 0.0, 0.2, 1.0)
        let radius = expanded ? IslandMetrics.expandedCorner : IslandMetrics.collapsedCorner

        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(curve)
        container.layer?.cornerRadius = radius
        CATransaction.commit()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.allowsImplicitAnimation = true
            context.timingFunction = curve
            panel.animator().setFrame(target, display: true)
        }

        if expanded { media.refresh() }
    }

    /// 导航里的隔空投送：先选文件，再交给系统分享面板。
    private func pickFilesAndAirDrop() {
        NSApp.activate(ignoringOtherApps: true)
        let picker = NSOpenPanel()
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = true
        picker.prompt = "隔空投送"
        picker.message = "选择要隔空投送的文件"
        picker.level = .floating
        picker.begin { [weak self] response in
            guard response == .OK, !picker.urls.isEmpty else { return }
            self?.sendViaAirDrop(picker.urls)
        }
    }

    /// 把文件丢给系统 AirDrop 分享面板。
    private func sendViaAirDrop(_ urls: [URL]) {
        let items: [NSItemProvider] = urls.compactMap { NSItemProvider(contentsOf: $0) }
        guard let service = NSSharingService(named: .sendViaAirDrop) else {
            for url in urls { NSWorkspace.shared.open(url) }
            return
        }
        service.perform(withItems: items)
    }

    private func screenChanged() {
        model.topInset = ScreenGeometry.barHeight(ScreenGeometry.targetScreen())
        model.notchWidth = ScreenGeometry.notchWidth(ScreenGeometry.targetScreen()) ?? 0
        let screen = ScreenGeometry.targetScreen()
        let target = model.expanded
            ? ScreenGeometry.expandedFrame(
                screen: screen,
                width: IslandMetrics.expandedWidth,
                height: IslandMetrics.expandedHeight + model.topInset
            )
            : ScreenGeometry.collapsedFrame(
                screen: screen,
                extraWidth: IslandMetrics.collapsedExtraWidth
            )
        panel.setFrame(target, display: true)
    }
}