import AppKit
import Combine
import SwiftUI
import QuartzCore

@MainActor
final class IslandWindowController {
    private let panel: IslandPanel
    private let model = IslandViewModel()
    private let media = MediaController.shared
    private let lyrics = LyricsEngine.shared

    private let container = DropContainerView(frame: .zero)
    private weak var hostView: NSView?
    private let taskHit = CollapsedTaskHitView(frame: .zero)
    private let taskBar = CollapsedTaskBarView(frame: .zero)
    private var hoverTimer: Timer?
    private var pinned = Demo.enabled

    private var collapseWork: DispatchWorkItem?
    private var expandWork: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    /// 切换桌面后把面板重新提到当前 Space，避免 WindowServer 重挂载时闪一帧。
    private var spaceObserver: NSObjectProtocol?
    private var lastPointer = NSPoint(x: -1, y: -1)
    /// 任务完成提示：直接在岛里显示，窗口临时变高一点，不再另开系统窗口。
    private var noticeWork: DispatchWorkItem?
    private var noticeActive = false
    private var harnessSub: AnyCancellable?
    /// 设置页比普通面板高，切分区时窗口要跟着改高度。
    private var sectionSub: AnyCancellable?
    /// 日历展开全部日程时窗口再长高。
    private var agendaHeightSub: AnyCancellable?
    /// 收起态任务行的屏幕矩形：非激活面板的首击偶尔落到宿主上，用本地事件兜一层。
    private var taskRowScreenRect: CGRect?
    private var clickMonitor: Any?
    /// 收起态多任务轮播：每 6 秒换一个正在跑的任务。
    private static let taskCycleInterval: TimeInterval = 6.0
    private var runningTasks: [HarnessTask] = []
    private var taskCycleTimer: Timer?
    private var taskCycleIndex = 0
    /// 收起态进度条的起点：先显示一段可见进度，再按时间缓慢爬。
    private var taskBarTaskID: String?
    private var taskBarStartedAt = Date()
    /// 任务刚结束、正在把底条补到 100% 的短暂状态。
    private var finishingTask: HarnessTask?
    private var finishingWork: DispatchWorkItem?
    /// 提示条高度（不含刘海那一段）。
    static let noticeHeight: CGFloat = 56

    init() {
        let screen = ScreenGeometry.targetScreen()
        let frame = ScreenGeometry.collapsedFrame(
            screen: screen,
            extraWidth: IslandMetrics.collapsedExtraWidth + IslandMetrics.surfaceBleed * 2,
            topOverhang: IslandMetrics.surfaceOverhang
        )
        panel = IslandPanel(contentRect: frame)
        model.topInset = ScreenGeometry.barHeight(screen)
        model.notchWidth = ScreenGeometry.notchWidth(screen) ?? 0

        let root = IslandRootView(
            media: media,
            lyrics: lyrics,
            model: model,
            harness: HarnessService.shared,
            onAirdrop: { Task { @MainActor in self.pickFilesAndAirDrop() } },
            onSettings: { Task { @MainActor in self.openSettings() } }
        )
        let host = IslandHostingView(rootView: root)
        host.autoresizingMask = [.width, .height]

        // 用普通 NSView 兜住 hosting view：否则 NSHostingView 会按内容尺寸反向改窗口大小
        container.frame = NSRect(origin: .zero, size: frame.size)
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        // 黑色底交给 SwiftUI 的 IslandSurfaceShape 画：上沿要做反向圆角，
        // 继续用 CALayer 的 cornerMask 只能圆两个角，做不出内凹的形状。
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.layer?.masksToBounds = false
        host.frame = NSRect(
            x: 0,
            y: 0,
            width: container.bounds.width,
            height: container.bounds.height - IslandMetrics.surfaceOverhang
        )
        hostView = host
        container.addSubview(host)

        // 进度条用 AppKit 子视图叠在 SwiftUI 宿主之上：收起态底部区域由它自己画，不参与 SwiftUI 布局。
        // 高度收到 3pt，贴住窗口下边界，左右不再留 18pt 内缩。
        taskBar.frame = NSRect(
            x: IslandMetrics.surfaceBleed,
            y: 4,
            width: container.bounds.width - IslandMetrics.surfaceBleed * 2,
            height: 4
        )
        taskBar.autoresizingMask = [.minXMargin, .maxXMargin]
        taskBar.onClick = { [weak self] in self?.openDisplayedTask() }
        container.addSubview(taskBar, positioned: .above, relativeTo: host)

        taskHit.isHidden = true
        taskHit.onTap = { [weak self] in self?.openDisplayedTask() }
        container.addSubview(taskHit, positioned: .above, relativeTo: host)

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

        // 非激活面板的首击偶尔会落到 SwiftUI 宿主上，SwiftUI 的 onTap 接不到。
        // 只要落点还在收起态任务行，就把这次点击算作「打开 DSH」。
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            guard self.model.taskActive, !self.model.expanded, !self.noticeActive else { return event }
            guard let row = self.taskRowScreenRect, row.contains(NSEvent.mouseLocation) else { return event }
            self.openDisplayedTask()
            return nil
        }
    }

    deinit {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        taskCycleTimer?.invalidate()
        finishingWork?.cancel()
    }

    /// 新建日程时把面板变成 key window 并短暂激活应用，确保输入框能接收键盘。
    func focusComposer() {
        if !NSApp.isActive {
            composerPreviousApp = NSWorkspace.shared.frontmostApplication
            composerPreviousPolicy = NSApp.activationPolicy()
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        panel.makeKeyAndOrderFront(nil)
        // SwiftUI 的 TextField 要等这一轮 body 更新完才进视图树，下一拍再抢第一响应者。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.focusFirstTextField()
        }
    }

    /// 把键盘焦点落到新建日程的标题输入框，点一下空白就能直接打字。
    private func focusFirstTextField() {
        guard let content = panel.contentView else { return }
        if let field = Self.firstEditableTextField(in: content) {
            panel.makeFirstResponder(field)
        }
    }

    private static func firstEditableTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, !field.isHidden, field.alphaValue > 0.01 {
            return field
        }
        for child in view.subviews {
            if let field = firstEditableTextField(in: child) { return field }
        }
        return nil
    }

    /// 结束新建后交还键盘焦点，岛仍保持置顶。
    func endComposerFocus() {
        panel.resignKey()
        panel.orderFrontRegardless()
        if NSApp.isActive, let previous = composerPreviousApp, previous != NSRunningApplication.current {
            previous.activate(options: [])
        }
        if let policy = composerPreviousPolicy {
            NSApp.setActivationPolicy(policy)
            composerPreviousPolicy = nil
        }
        composerPreviousApp = nil
    }

    private var composerPreviousApp: NSRunningApplication?
    private var composerPreviousPolicy: NSApplication.ActivationPolicy?

    func show() {
        media.start()
        lyrics.bind(to: media)

        // 任何会话从「运行中」变成「空闲」，先让收起态进度条补到 100%，
        // 再弹完成提示；展开态或已有提示时保持原来的直接提示。
        HarnessService.shared.onTaskFinished = { task in
            IslandWindowController.shared?.handleTaskFinished(task)
        }
        // 有任务在跑时收起态向下长出任务条，任务结束后自动收回
        harnessSub = HarnessService.shared.$tasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tasks in
                MainActor.assumeIsolated {
                    self?.applyTaskActivity(tasks)
                }
            }
        HarnessService.shared.start()

        // 媒体、任务和设置页高度不同；导航切换后把窗口高度跟上。
        sectionSub = model.$section
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.model.expanded, !self.noticeActive else { return }
                    if self.model.section != .calendar { self.model.agendaExpanded = false }
                    self.animateFrame(expanded: true, notice: false)
                }
            }

        agendaHeightSub = model.$agendaExpanded
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.model.expanded,
                          self.model.section == .calendar, !self.noticeActive else { return }
                    self.animateFrame(expanded: true, notice: false)
                }
            }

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

        // canJoinAllSpaces 的窗口本身就在新 Space 上；切换完成后补一次 orderFront，
        // 把 WindowServer 过渡期间被压到桌面快照下面的那一帧提回来。
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                guard let self = IslandWindowController.shared, self.panel.isVisible else { return }
                self.panel.alphaValue = 1
                self.panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                // Space 动画会把窗口一起拖走；切换完成后把位置拉回屏幕顶部中心。
                self.panel.setFrame(
                    self.targetFrame(expanded: self.model.expanded, notice: self.noticeActive),
                    display: false
                )
                self.panel.orderFrontRegardless()
            }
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

        // 调试：ISLAND_SETTINGS_TEST=1 直接在岛里展开设置页，便于截图验证
        if ProcessInfo.processInfo.environment["ISLAND_SETTINGS_TEST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                MainActor.assumeIsolated {
                    self?.pinned = true
                    self?.openSettings()
                }
            }
        }

        // 调试：ISLAND_TOAST_TEST=1 显示一条假的完成提示，便于截图验证
        if ProcessInfo.processInfo.environment["ISLAND_TOAST_TEST"] == "1" {
            let toastTitle = ProcessInfo.processInfo.environment["ISLAND_TOAST_TITLE"]
                ?? "把播放源选择器接入 DSH 任务面板"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                MainActor.assumeIsolated {
                    IslandWindowController.shared?.showNotice(title: toastTitle)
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
            if forced == .calendar { CalendarService.shared.start() }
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
        // 提示条显示期间不响应悬停，免得提示还没看完岛就自己收起来
        guard !pinned, !noticeActive else { return }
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
            guard !model.expanded else { return }
            // 收起态任务行是点击目标：悬停不展开，否则展开动画会把这一击吞掉。
            let hitScreen = taskHit.isHidden ? .zero : CGRect(
                x: panel.frame.minX + taskHit.frame.minX,
                y: panel.frame.minY + taskHit.frame.minY,
                width: taskHit.frame.width,
                height: taskHit.frame.height
            )
            let onTaskRow = !taskHit.isHidden && hitScreen.contains(mouse)
            // 想展开岛，把指针移到封面/底栏等任务行以外的地方即可。
            if onTaskRow {
                expandWork?.cancel()
                expandWork = nil
                return
            }
            guard expandWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.expandWork = nil
                guard let self else { return }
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
                self.collapseWork = nil
                self.setExpanded(false)
            }
            collapseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }
    }

    private func applyTaskActivity(_ tasks: [HarnessTask]) {
        // 任务刚结束、底条正在补 100% 时，HarnessService 已经把 tasks 置空；
        // 这里先把收起态任务条留在原位，等收尾动画结束再交给完成提示。
        if let finishing = finishingTask {
            // 收尾动画期间即使还有别的任务在跑，也先把这条任务的绿条播完；
            // 其余任务留在 runningTasks 里，动画结束后再接回去。
            let running = tasks.filter { $0.running }
            runningTasks = running
            taskCycleIndex = min(taskCycleIndex, max(0, running.count - 1))
            model.taskCycleIndex = taskCycleIndex
            model.displayedTask = finishing
            model.taskActive = true
            model.taskExtraCount = running.count
            syncTaskBar()
            return
        }

        let running = tasks.filter { $0.running }
        runningTasks = running
        let active = !running.isEmpty
        let extra = max(0, running.count - 1)
        // 尽量跟着当前显示的任务走；它结束了才回退到同下标的另一条。
        if let currentID = model.displayedTask?.id,
           let index = running.firstIndex(where: { $0.id == currentID }) {
            taskCycleIndex = index
        } else {
            taskCycleIndex = min(taskCycleIndex, max(0, running.count - 1))
        }
        model.taskCycleIndex = taskCycleIndex
        model.displayedTask = running.isEmpty ? nil : running[taskCycleIndex]
        let changed = model.taskActive != active || model.taskExtraCount != extra
        model.taskActive = active
        model.taskExtraCount = extra
        syncTaskBar()
        guard changed else { return }
        DebugLog.line("task bar active=\(active) extra=\(extra)")
        // 展开态和提示条态有自己的尺寸，等回到收起态再按新状态重算
        guard !model.expanded, !noticeActive else { return }
        animateFrame(expanded: false, notice: false)
    }

    /// 收起态高度：单任务 64，多任务 72（给标题行后面的折叠虚影留空间）。
    private var collapsedTaskHeight: CGFloat? {
        guard model.taskActive else { return nil }
        return model.taskExtraCount > 0
            ? IslandMetrics.collapsedTaskStackHeight
            : IslandMetrics.collapsedTaskHeight
    }

    /// 任务条只在「收起态 + 有任务 + 没有完成提示」时露出来。
    private func syncTaskBar() {
        let collapsed = ScreenGeometry.collapsedFrame(
            screen: ScreenGeometry.targetScreen(),
            extraWidth: IslandMetrics.collapsedExtraWidth + IslandMetrics.surfaceBleed * 2,
            height: collapsedTaskHeight,
            topOverhang: IslandMetrics.surfaceOverhang
        )
        let settled = abs(panel.frame.width - collapsed.width) < 1
            && abs(panel.frame.height - collapsed.height) < 1
        let show = model.taskActive && !model.expanded && !noticeActive && settled
        taskBar.isHidden = !show
        taskHit.isHidden = !show
        // 隐藏时连透明度一起收掉：窗口尺寸动画会短暂复用旧图层，只 isHidden 还会露出残影。
        taskBar.alphaValue = show ? 1 : 0
        if show {
            startTaskCycleIfNeeded()
        } else {
            stopTaskCycle()
        }
        if show, let task = model.displayedTask ?? HarnessService.shared.primaryRunning {
            let isFinishing = finishingTask?.id == task.id
            if !isFinishing, taskBarTaskID != task.id {
                taskBarTaskID = task.id
                taskBarStartedAt = Date()
            }
            let progress = isFinishing ? 1.0 : collapsedProgress(for: task)
            let finishDuration = isFinishing ? finishTiming(for: task).fill : 0.32
            taskBar.update(
                progress: progress,
                running: true,
                animated: true,
                duration: finishDuration
            )
            // 用目标高度而不是 container.bounds：窗口从 38 长到 72 的动画期间，
            // bounds 还是旧值，按它算会把命中层放到窗口外面去。
            let targetHeight = collapsedTaskHeight ?? IslandMetrics.collapsedTaskHeight
            taskHit.frame = NSRect(
                x: IslandMetrics.surfaceBleed,
                y: targetHeight - model.topInset - 18,
                width: collapsed.width - IslandMetrics.surfaceBleed * 2,
                height: 18
            )
            taskRowScreenRect = CGRect(
                x: panel.frame.minX + taskHit.frame.minX,
                y: panel.frame.minY + taskHit.frame.minY,
                width: taskHit.frame.width,
                height: taskHit.frame.height
            )
        }
        // 任务条不可见时（展开、提示、动画中）清掉命中矩形，别让它抢走提示条的点击。
        if !show {
            taskRowScreenRect = nil
            if !model.taskActive { taskBarTaskID = nil }
        }
    }

    /// 收起态没有展开面板的详细信息，先给一小段可见进度，再用慢指数往上爬；
    /// 真实 todo 比例更大时以真实值为准，最后 8% 留给完成收尾动画。
    private func collapsedProgress(for task: HarnessTask) -> Double {
        let actual = task.progress ?? 0
        let elapsed = max(0, Date().timeIntervalSince(taskBarStartedAt))
        let headStart = 0.22 + 0.13 * (1 - exp(-elapsed / 55))
        let creep = 0.22 * (1 - exp(-elapsed / 260))
        return min(0.92, max(actual, headStart + creep))
    }

    /// 任务结束：收起态且底条正在显示时，先把底条补满并变绿，再弹成功提示。
    private func handleTaskFinished(_ task: HarnessTask) {
        // 多任务时也先给刚结束的这条播补满动画，不要求它是当前轮播到的那条。
        let canFinishBar = !model.expanded
            && !noticeActive
            && (model.taskActive || model.displayedTask?.id == task.id || HarnessService.shared.tasks.contains { $0.running })
        DebugLog.line("finish branch can=\(canFinishBar) expanded=\(model.expanded) active=\(model.taskActive) hidden=\(taskBar.isHidden) displayed=\(model.displayedTask?.id ?? "nil") others=\(HarnessService.shared.tasks.contains { $0.running })")
        guard canFinishBar else {
            showNotice(title: task.title, lastActive: task.lastActive, source: task.source)
            return
        }

        finishingWork?.cancel()
        let finishing = activeSnapshot(of: task)
        let timing = finishTiming(for: task)
        finishingTask = finishing
        model.displayedTask = finishing
        model.taskActive = true
        model.taskExtraCount = max(0, HarnessService.shared.tasks.filter { $0.running }.count)
        syncTaskBar()
        // syncTaskBar 在窗口尚未稳定时可能仍把底条藏着；收尾动画必须可见。
        taskBar.isHidden = false
        taskBar.update(progress: 1, running: true, animated: true, duration: timing.fill)

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.completeTaskBarAnimation(task) }
        }
        finishingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timing.delay, execute: work)
    }

    /// 完成提示拿到的是已经变成 idle 的任务；补条动画期间仍按“运行中”显示，
    /// 免得绿色进度条旁边突然出现「空闲」。
    private func activeSnapshot(of task: HarnessTask) -> HarnessTask {
        HarnessTask(
            id: task.id,
            source: task.source,
            title: task.title,
            running: true,
            completed: task.completed,
            inProgress: task.inProgress,
            total: task.total,
            step: task.step,
            lastActive: task.lastActive,
            turnStartedAt: task.turnStartedAt
        )
    }

    private func completeTaskBarAnimation(_ task: HarnessTask) {
        guard finishingTask?.id == task.id else { return }
        finishingTask = nil
        finishingWork = nil

        let remaining = HarnessService.shared.tasks.filter { $0.running && $0.id != task.id }
        runningTasks = remaining
        taskCycleIndex = 0
        model.taskCycleIndex = 0
        model.taskActive = !remaining.isEmpty
        model.taskExtraCount = max(0, remaining.count - 1)
        model.displayedTask = remaining.first
        // 先彻底收起旧任务条，再开始提示条的窗口动画，避免绿条和提示叠一帧。
        taskBar.isHidden = true
        taskHit.isHidden = true
        taskBar.alphaValue = 0
        // SwiftUI 的收起行还有 0.2s 淡出；等它走完再插提示，避免两行文字叠一帧。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
            Task { @MainActor in
                guard let self, self.model.notice == nil else { return }
                self.showNotice(title: task.title, lastActive: task.lastActive, source: task.source)
            }
        }
    }

    /// ChatGPT 的轮次短，收尾动画比 DSH 快一档。
    private func finishTiming(for task: HarnessTask) -> (fill: CFTimeInterval, delay: TimeInterval) {
        task.source == .chatgpt ? (0.42, 0.50) : (0.55, 0.72)
    }

    /// 多任务时启动收起态轮播；单任务、展开态、提示条期间都停掉。
    private func startTaskCycleIfNeeded() {
        guard finishingTask == nil, runningTasks.count > 1, model.taskActive, !model.expanded, !noticeActive else {
            stopTaskCycle()
            return
        }
        guard taskCycleTimer == nil else { return }
        let timer = Timer(timeInterval: Self.taskCycleInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advanceTaskCycle() }
        }
        timer.tolerance = 0.4
        RunLoop.main.add(timer, forMode: .common)
        taskCycleTimer = timer
    }

    private func stopTaskCycle() {
        taskCycleTimer?.invalidate()
        taskCycleTimer = nil
    }

    private func advanceTaskCycle() {
        guard finishingTask == nil, runningTasks.count > 1, model.taskActive, !model.expanded, !noticeActive else {
            stopTaskCycle()
            return
        }
        taskCycleIndex = (taskCycleIndex + 1) % runningTasks.count
        model.taskCycleIndex = taskCycleIndex
        model.displayedTask = runningTasks[taskCycleIndex]
        syncTaskBar()
    }

    /// 打开岛内设置：设置键在展开态才可见，展开后只改分区，窗口高度由 sectionSub 跟进。
    private func openSettings() {
        model.section = .settings
        if !model.expanded {
            setExpanded(true)
        }
    }

    private func setExpanded(_ expanded: Bool) {
        guard model.expanded != expanded else { return }
        DebugLog.line("setExpanded \(expanded) section=\(model.section.rawValue)")
        model.expanded = expanded
        // 收起时设置页一并关闭，下次展开回到媒体，避免一悬停又弹回设置。
        if !expanded, model.section == .settings {
            model.section = .media
        }
        syncTaskBar()
        media.setActive(expanded)
        // 收起时把播放源选择器也收掉，下次展开还是干净的单曲视图
        if !expanded {
            model.sourcePickerOpen = false
            model.agendaExpanded = false
        }
        animateFrame(expanded: expanded, notice: noticeActive)
        if expanded {
            media.refresh()
        }
    }

    // MARK: - 任务完成提示（画在岛里）

    /// 收起态/任务条上点的那条会话：跳到 DSH 里对应的会话。
    private func openDisplayedTask() {
        guard let task = model.displayedTask ?? HarnessService.shared.primaryRunning else {
            HarnessLink.focus()
            return
        }
        HarnessLink.open(task: task)
    }

    /// 收起态收到提示：岛先长成「展开宽 + 提示条高」的临时尺寸，4.6 秒后收回去。
    /// 已经展开时就保持展开尺寸，提示条压在内容上方，看完自动消失。
    func showNotice(
        title: String,
        lastActive: Date = Date(),
        source: HarnessTaskSource = .dsh,
        kind: IslandNoticeKind = .task
    ) {
        taskBar.alphaValue = 0
        taskBar.isHidden = true
        taskHit.isHidden = true
        model.notice = IslandNotice(title: title, lastActive: lastActive, source: source, kind: kind)
        expandWork?.cancel()
        expandWork = nil
        collapseWork?.cancel()
        collapseWork = nil
        if !noticeActive {
            noticeActive = true
            syncTaskBar()
            // 已经展开时保持展开尺寸，只把提示压在内容上方；收起时才临时借用展开宽度
            animateFrame(expanded: model.expanded, notice: !model.expanded)
        }
        noticeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.hideNotice() }
        }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.6, execute: work)
    }

    /// 充到设定容量时由 PowerService 触发，复用任务提示的临时窗口高度与 4.6 秒自动消失。
    func showChargeNotice(level: Int) {
        showNotice(title: "已充到 \(level)%", kind: .charge)
    }

    private func hideNotice() {
        guard noticeActive else { return }
        noticeActive = false
        model.notice = nil
        animateFrame(expanded: model.expanded, notice: false)
        // 等提示的淡出动画走完再恢复任务条，避免两行文字短暂叠在一起。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
            guard let self, !self.noticeActive, self.model.notice == nil else { return }
            self.syncTaskBar()
        }
    }

    /// 岛的目标尺寸：提示态借用展开宽度，高度只留 topInset + 提示条。
    private func targetFrame(expanded: Bool, notice: Bool) -> CGRect {
        let screen = ScreenGeometry.targetScreen()
        if notice && !expanded {
            return ScreenGeometry.expandedFrame(
                screen: screen,
                width: IslandMetrics.expandedWindowWidth,
                height: model.topInset + Self.noticeHeight,
                topOverhang: IslandMetrics.surfaceOverhang
            )
        }
        return expanded
            ? ScreenGeometry.expandedFrame(
                screen: screen,
                width: IslandMetrics.expandedWindowWidth,
                height: model.contentHeight + model.topInset,
                topOverhang: IslandMetrics.surfaceOverhang
            )
            : ScreenGeometry.collapsedFrame(
                screen: screen,
                extraWidth: IslandMetrics.collapsedExtraWidth + IslandMetrics.surfaceBleed * 2,
                height: collapsedTaskHeight,
                topOverhang: IslandMetrics.surfaceOverhang
            )
    }

    /// 展开慢一点、收得快一点，都是先快后缓的缓出。
    private func animateFrame(expanded: Bool, notice: Bool) {
        let target = targetFrame(expanded: expanded, notice: notice)
        let duration: TimeInterval = expanded ? 0.36 : 0.24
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
        } completionHandler: { [weak self] in
            Task { @MainActor in self?.syncTaskBar() }
        }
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
                width: IslandMetrics.expandedWindowWidth,
                height: model.contentHeight + model.topInset,
                topOverhang: IslandMetrics.surfaceOverhang
            )
            : ScreenGeometry.collapsedFrame(
                screen: screen,
                extraWidth: IslandMetrics.collapsedExtraWidth + IslandMetrics.surfaceBleed * 2,
                height: collapsedTaskHeight,
                topOverhang: IslandMetrics.surfaceOverhang
            )
        panel.setFrame(target, display: true)
    }
}