import AppKit
import Combine
import SwiftUI
import QuartzCore

@MainActor
final class IslandWindowController {
    let panel: IslandPanel
    let model = IslandViewModel()
    /// 展开 / 收起共用的单条进度时间轴。
    let transition = IslandTransitionDriver()
    let media = MediaController.shared
    let lyrics = LyricsEngine.shared

    let container = DropContainerView(frame: .zero)
    weak var hostView: NSView?
    let taskHit = CollapsedTaskHitView(frame: .zero)
    let taskBar = CollapsedTaskBarView(frame: .zero)
    /// 收起态下方独立的歌词 / 链接胶囊。
    let capsulePanel: CapsulePanel
    let capsuleModel = CapsuleModel.shared
    var capsuleHost: NSHostingView<ScaledCapsuleHost>?
    var capsuleSub: AnyCancellable?
    var capsuleClickMonitor: Any?
    var capsuleVisible = false
    var hoverTimer: Timer?
    var pinned = Demo.enabled

    var collapseWork: DispatchWorkItem?
    var expandWork: DispatchWorkItem?
    var screenObserver: NSObjectProtocol?
    /// 切换桌面后把面板重新提到当前 Space，避免 WindowServer 重挂载时闪一帧。
    var spaceObserver: NSObjectProtocol?
    var arrivalUnlockObserver: NSObjectProtocol?
    var arrivalLockObserver: NSObjectProtocol?
    var arrivalSessionObserver: NSObjectProtocol?
    /// 解锁可能同时触发 distributed 与 workspace 两种通知，短时间内只播放一次进场动画。
    var lastArrivalTrigger = Date.distantPast
    /// 锁屏进场：CA mask 是否生效、当前方向（1=展开、-1=收回）与收尾工作。
    var arrivalActive = false
    var arrivalDirection = 0
    var arrivalMaskLayer: CAShapeLayer?
    var arrivalCompletionWork: DispatchWorkItem?
    var arrivalGeneration = 0
    /// 进场动画期间遇到收起态窗口高度变化（比如任务条出现）先记下来，动画结束后再改窗口。
    var arrivalDeferredFrameUpdate = false
    var lastPointer = NSPoint(x: -1, y: -1)
    /// 任务完成提示：直接在岛里显示，窗口临时变高一点，不再另开系统窗口。
    var noticeWork: DispatchWorkItem?
    var noticeActive = false
    /// 消息通知队列：5 秒自动收起、展开保持、点消息打开并移除、点外面或 Esc 收起。
    var notificationAutoDismissWork: DispatchWorkItem?
    var notificationPending: [IslandMessage] = []
    var notificationFlushWork: DispatchWorkItem?
    var notificationWasExpandedBefore = false
    var notificationMonitors: [Any] = []
    /// 通知队列收起动画期间忽略仍停在旧卡片位置上的指针，避免退出通知后立刻被悬停成媒体面板。
    var notificationHoverSuppressedUntil = Date.distantPast
    /// 关闭最后一个通知来源时，收起途中不让胶囊随岛底浮上来；
    /// 到位后由收尾的 updateCapsulePresentation 直接放到终点，避免再弹一次。
    var suppressCapsuleTransition = false
    var harnessSub: AnyCancellable?
    var taskProgressSub: AnyCancellable?
    /// 接入电源的 3 秒闪屏优先占满岛体：收起态的任务条先让位，结束后再接回。
    var powerSub: AnyCancellable?
    /// 设置页比普通面板高，切分区时窗口要跟着改高度。
    var sectionSub: AnyCancellable?
    /// 日历展开全部日程时窗口再长高。
    var agendaHeightSub: AnyCancellable?
    /// 岛内字体或字号变化后，通知卡片按新字体重新量高度，窗口跟着伸缩。
    var notificationAppearanceSub: AnyCancellable?
    /// 备忘录列表、标题、事项或输入状态改变后，按内容重新计算面板高度。
    var notesHeightSub: AnyCancellable?
    /// 收起态任务行的屏幕矩形：非激活面板的首击偶尔落到宿主上，用本地事件兜一层。
    var taskRowScreenRect: CGRect?
    var clickMonitor: Any?
    /// 展开态媒体快捷键：空格播放/暂停，⌘←/⌘→ 上一首/下一首。
    /// 优先用可拦截的全局 event tap，拿不到权限时退回 NSEvent 监视器。
    var mediaKeyTap: CFMachPort?
    var mediaKeyTapSource: CFRunLoopSource?
    var mediaKeyMonitors: [Any] = []
    /// 已经被我们拦下的按键，keyUp 也要一起吞掉，避免漏给当前应用。
    var mediaKeyConsumedKeys: Set<Int64> = []
    /// 锁定时监听岛体的双击、双指点击，以及解锁胶囊上的点击。
    var lockEventMonitors: [Any] = []
    var unlockPanel: CapsulePanel?
    var unlockHost: NSHostingView<UnlockPromptView>?
    /// 收起态多任务轮播：每 6 秒换一个正在跑的任务。
    static let taskCycleInterval: TimeInterval = 6.0
    var runningTasks: [HarnessTask] = []
    var taskCycleTimer: Timer?
    var taskCycleIndex = 0
    /// 收起态进度条的起点：先显示一段可见进度，再按时间缓慢爬。
    var taskBarTaskID: String?
    var taskBarStartedAt = Date()
    /// 任务刚结束、正在把底条补到 100% 的短暂状态。
    var finishingTask: HarnessTask?
    var finishingWork: DispatchWorkItem?
    /// 补条结束到完成提示之间的短延迟；关掉开关时一并撤销，避免隐藏的进度条补发提示。
    var completionNoticeWork: DispatchWorkItem?
    var completionNoticeGeneration = 0
    /// 提示条高度（不含刘海那一段）。
    static let noticeHeight: CGFloat = IslandMetrics.noticeHeight

    /// 固定大窗口 PoC：主面板尺寸固定为能容纳最高展开内容的大小，
    /// 动画期间不再改窗口 frame，只改 SwiftUI 里当前可见的形状。
    static func fixedPanelFrame(screen: NSScreen) -> CGRect {
        let s = ScreenGeometry.layoutScale(screen)
        let visibleHeight = ScreenGeometry.barHeight(screen) + IslandMetrics.cameraHeight * s
        return ScreenGeometry.expandedFrame(
            screen: screen,
            width: IslandMetrics.expandedWindowWidth * s,
            height: visibleHeight,
            topOverhang: IslandMetrics.surfaceOverhang * s
        )
    }

    init() {
        let screen = ScreenGeometry.targetScreen()
        let scale = ScreenGeometry.layoutScale(screen)
        let collapsedFrame = ScreenGeometry.collapsedFrame(
            screen: screen,
            extraWidth: (IslandMetrics.collapsedExtraWidth + IslandMetrics.surfaceBleed * 2) * scale,
            topOverhang: IslandMetrics.surfaceOverhang * scale
        )
        let frame = IslandFlags.fixedPanel
            ? Self.fixedPanelFrame(screen: screen)
            : collapsedFrame
        panel = IslandPanel(contentRect: frame)
        capsulePanel = CapsulePanel(contentRect: Self.capsuleFrame(below: collapsedFrame, screen: screen))
        model.topInset = ScreenGeometry.barHeight(screen)
        model.notchWidth = ScreenGeometry.layoutNotchWidth(screen)
        model.screenScale = scale

        let root = IslandRootView(
            media: media,
            lyrics: lyrics,
            model: model,
            harness: HarnessService.shared,
            motion: transition,
            onAirdrop: { [weak self] in
                Task { @MainActor [weak self] in self?.pickFilesAndAirDrop() }
            },
            onSettings: { [weak self] in
                Task { @MainActor [weak self] in self?.openSettings() }
            },
            onToggleLock: { [weak self] in self?.toggleLockFromNavigation() }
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
            height: container.bounds.height - IslandMetrics.surfaceOverhang * scale
        )
        hostView = host
        container.addSubview(host)

        // 收起态下方的独立胶囊：单独一个面板，和岛隔 8pt；展开时直接收起。
        // A 方案：30 高、上下 15（半径 = 高度/2），剥离/浮出动画不变。
        let capsuleRoot = ScaledCapsuleHost(
            model: model,
            capsule: capsuleModel,
            topRadius: IslandMetrics.capsuleHeight / 2,
            bottomRadius: IslandMetrics.capsuleHeight / 2
        )
        let capsuleHost = NSHostingView(rootView: capsuleRoot)
        capsuleHost.autoresizingMask = [.width, .height]
        capsuleHost.wantsLayer = true
        capsuleHost.layer?.backgroundColor = NSColor.clear.cgColor
        self.capsuleHost = capsuleHost
        capsulePanel.contentView = capsuleHost

        // 进度条用 AppKit 子视图叠在 SwiftUI 宿主之上：收起态底部区域由它自己画，不参与 SwiftUI 布局。
        // 高度收到 3pt，贴住窗口下边界，左右不再留 18pt 内缩。
        taskBar.frame = NSRect(
            x: IslandMetrics.surfaceBleed * scale,
            y: 4 * scale,
            width: container.bounds.width - IslandMetrics.surfaceBleed * 2 * scale,
            height: 4 * scale
        )
        taskBar.designScale = scale
        taskBar.autoresizingMask = [.minXMargin, .maxXMargin]
        taskBar.onClick = { [weak self] in self?.openDisplayedTask() }
        container.addSubview(taskBar, positioned: .above, relativeTo: host)

        taskHit.isHidden = true
        taskHit.onTap = { [weak self] in self?.openDisplayedTask() }
        container.addSubview(taskHit, positioned: .above, relativeTo: host)

        container.onEnter = { [weak self] count in
            guard let self else { return }
            // 锁定收起态不响应任何悬停 / 拖入展开；文件仍可由系统拖放事件完成投送。
            guard !self.model.locked else { return }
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
                if !self.visibleIslandRect().contains(NSEvent.mouseLocation) {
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
        prepareInitialArrival()
        IslandWindowController.shared = self

        // 非激活面板的首击偶尔会落到 SwiftUI 宿主上，SwiftUI 的 onTap 接不到。
        // 只要落点还在收起态任务行，就把这次点击算作「打开 DSH」。
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            guard self.model.showsCollapsedTasks, !self.model.expanded, !self.noticeActive else { return event }
            guard let row = self.taskRowScreenRect, row.contains(NSEvent.mouseLocation) else { return event }
            self.openDisplayedTask()
            return nil
        }

        // 链接胶囊不是 key window，首击同样用本地事件兜住；只有链接态接收鼠标。
        capsuleClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self, self.capsuleVisible, !self.model.motionActive,
                  case .link = self.capsuleModel.content,
                  self.capsulePanel.frame.contains(NSEvent.mouseLocation) else { return event }
            self.capsuleModel.openLink()
            return nil
        }
        installMediaKeyShortcuts()
        installLockMonitors()
    }

    deinit {
        for monitor in mediaKeyMonitors { NSEvent.removeMonitor(monitor) }
        for monitor in lockEventMonitors { NSEvent.removeMonitor(monitor) }
        if let unlockPanel {
            MainActor.assumeIsolated { unlockPanel.orderOut(nil) }
        }
        if let source = mediaKeyTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let mediaKeyTap { CFMachPortInvalidate(mediaKeyTap) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let capsuleClickMonitor { NSEvent.removeMonitor(capsuleClickMonitor) }
        for monitor in notificationMonitors { NSEvent.removeMonitor(monitor) }
        notificationAutoDismissWork?.cancel()
        notificationFlushWork?.cancel()
        capsuleSub?.cancel()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        if let arrivalUnlockObserver { DistributedNotificationCenter.default().removeObserver(arrivalUnlockObserver) }
        if let arrivalLockObserver { DistributedNotificationCenter.default().removeObserver(arrivalLockObserver) }
        if let arrivalSessionObserver { NSWorkspace.shared.notificationCenter.removeObserver(arrivalSessionObserver) }
        arrivalCompletionWork?.cancel()
        arrivalMaskLayer?.removeAnimation(forKey: "arrival")
        taskCycleTimer?.invalidate()
        hoverTimer?.invalidate()
        hoverTimer = nil
        finishingWork?.cancel()
        completionNoticeWork?.cancel()
        noticeWork?.cancel()
        transition.cancel()
    }

    /// 新建日程时把面板变成 key window 并短暂激活应用，确保输入框能接收键盘。
    func focusComposer() {
        collapseWork?.cancel()
        collapseWork = nil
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
    func focusFirstTextField() {
        guard let content = panel.contentView else { return }
        if let field = Self.firstEditableTextField(in: content) {
            panel.makeFirstResponder(field)
        }
    }

    static func firstEditableTextField(in view: NSView) -> NSTextField? {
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
        guard !CalendarService.shared.isComposing, !NotesService.shared.isEditingText else { return }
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

    var composerPreviousApp: NSRunningApplication?
    var composerPreviousPolicy: NSApplication.ActivationPolicy?

    func show() {
        media.start()
        lyrics.bind(to: media)
        SystemNotificationService.shared.onMessage = { [weak self] message in
            MainActor.assumeIsolated {
                self?.receiveNotification(message) ?? false
            }
        }
        SystemNotificationService.shared.onInIslandEnabledChange = { [weak self] enabled in
            MainActor.assumeIsolated {
                self?.applyInIslandNotificationsEnabled(enabled)
            }
        }
        SystemNotificationService.shared.onAppEnabledChange = { [weak self] bundleID, enabled in
            MainActor.assumeIsolated {
                self?.applyNotificationAppEnabled(bundleID, enabled: enabled)
            }
        }
        SystemNotificationService.shared.start()

        capsuleSub = capsuleModel.$content
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateCapsulePresentation(animated: true) }
            }
        capsuleModel.start()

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
        taskProgressSub = model.$taskProgressEnabled
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                MainActor.assumeIsolated {
                    self?.taskProgressPreferenceChanged(to: enabled)
                }
            }
        powerSub = PowerService.shared.$showsCharging
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.chargingPresentationChanged()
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
                    if self.model.section != .notes { NotesService.shared.endTextEditingForNavigation() }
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

        notesHeightSub = NotesService.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.model.expanded,
                              self.model.section == .notes, !self.noticeActive else { return }
                        self.animateFrame(expanded: true, notice: false)
                    }
                }
            }

        notificationAppearanceSub = IslandAppearanceSettings.shared.$current
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.model.expanded,
                          self.model.notificationVisible, !self.noticeActive else { return }
                    self.animateFrame(expanded: true, notice: false)
                }
            }

        warmUpExpandedRender()
        panel.orderFrontRegardless()
        beginArrivalOnLaunch()
        updateCapsulePresentation(animated: false)
        if IslandFlags.fixedPanel {
            syncTaskBar()
        }

        // 调试：ISLAND_CAPSULE_CORNER_DEMO=1 在岛下方并排显示两种圆角方案，便于截图对比
        CapsuleCornerDemo.showIfRequested(islandFrame: panel.frame)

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
                let target = self.targetFrame(expanded: self.model.expanded, notice: self.noticeActive)
                if self.transition.isRunning {
                    self.transition.snap(to: target, progress: self.model.expanded ? 1 : 0)
                    self.model.motionActive = false
                }
                if IslandFlags.fixedPanel {
                    self.panel.setFrame(
                        Self.fixedPanelFrame(screen: ScreenGeometry.targetScreen()),
                        display: false
                    )
                } else {
                    self.panel.setFrame(target, display: false)
                }
                self.panel.orderFrontRegardless()
                self.updateCapsulePresentation(animated: false)
                if self.capsuleVisible { self.capsulePanel.orderFrontRegardless() }
            }
        }
        installArrivalObservers()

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

        // 调试：ISLAND_MOTION_TEST=1 自动走一遍「展开 → 收起 → 再展开 → 收起」，
        // 配合 ISLAND_MOTION_LOG=1 检查反向时窗口 frame 与进度是否连续。
        if ProcessInfo.processInfo.environment["ISLAND_MOTION_TEST"] == "1" {
            pinned = true
            let steps: [(TimeInterval, Bool)] = [(0.8, true), (2.0, false), (3.2, true), (4.4, false)]
            for (delay, expanded) in steps {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    MainActor.assumeIsolated { self?.setExpanded(expanded) }
                }
            }
        }

        // 调试：ISLAND_RAPID_TEST=1 在展开/收起动画中途连续反向，检查单进度是否可中断、可续走。
        if ProcessInfo.processInfo.environment["ISLAND_RAPID_TEST"] == "1" {
            pinned = true
            let steps: [(TimeInterval, Bool)] = [
                (0.8, true), (1.05, false), (1.20, true), (1.45, false),
                (1.60, true), (1.85, false), (2.10, true), (2.80, false), (3.40, true),
            ]
            for (delay, expanded) in steps {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    MainActor.assumeIsolated { self?.setExpanded(expanded) }
                }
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
            if forced == .notes { NotesService.shared.refreshIfNeeded() }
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

    /// 启动时把展开内容离屏画一遍，让 CoreText 的字形位图与 SwiftUI 的首个显示列表在
    /// 这里完成，而不是拖到第一次展开动画的中途（实测首次展开会因此掉 50–90ms）。
    private func warmUpExpandedRender() {
        guard ProcessInfo.processInfo.environment["ISLAND_WARM"] != "0" else { return }
        let content = ExpandedIslandView(
            media: media,
            lyrics: lyrics,
            model: model,
            topInset: model.designTopInset
        )
        .frame(
            width: IslandMetrics.expandedWidth,
            height: model.contentHeight + model.designTopInset
        )
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2 * model.screenScale
        let started = CACurrentMediaTime()
        _ = renderer.cgImage
        DebugLog.line("warm expanded \(String(format: "%.1f", (CACurrentMediaTime() - started) * 1000))ms")
    }
}
