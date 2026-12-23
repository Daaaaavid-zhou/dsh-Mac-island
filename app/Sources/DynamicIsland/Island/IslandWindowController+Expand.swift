import AppKit
import Combine
import SwiftUI
import QuartzCore

@MainActor
extension IslandWindowController {
    // MARK: - 进出判断

    static weak var shared: IslandWindowController?

    /// 给任务完成提示定位用：岛现在是不是展开的
    var isExpanded: Bool { model.expanded }
    /// 相机面板当前是否真正显示：岛展开且分区停在相机。
    var isCameraPanelVisible: Bool { model.expanded && model.section == .camera }
    var panelFrame: CGRect { IslandFlags.fixedPanel ? currentIslandFrame() : panel.frame }

    /// 固定大窗口 PoC 下，当前可见岛体的宽度（不含左右 bleed），由同一条 progress 插值。
    var currentSurfaceWidth: CGFloat {
        let scale = model.screenScale
        let collapsed = model.notice != nil
            ? IslandMetrics.expandedWidth * scale
            : model.notchWidth + IslandMetrics.collapsedExtraWidth * scale
        let expanded = IslandMetrics.expandedWidth * scale
        let progress = min(1, max(0, transition.progress))
        return collapsed + (expanded - collapsed) * progress
    }

    /// 固定大窗口 PoC 下，当前可见岛体的高度，由同一条 progress 插值。
    var currentSurfaceHeight: CGFloat {
        let scale = model.screenScale
        let collapsed: CGFloat
        if model.notice != nil {
            collapsed = model.topInset + IslandMetrics.noticeHeight * scale
        } else if model.taskActive {
            let base = model.taskExtraCount > 0
                ? IslandMetrics.collapsedTaskStackHeight
                : IslandMetrics.collapsedTaskHeight
            collapsed = model.topInset + (base - IslandMetrics.referenceBarHeight) * scale
        } else {
            collapsed = model.topInset
        }
        let expanded = model.topInset + model.contentHeight * scale
        let progress = min(1, max(0, transition.progress))
        return collapsed + (expanded - collapsed) * progress
    }

    /// 固定大窗口 PoC 下，把当前可见岛体换算成旧路径里「那一刻窗口应有的 frame」。
    /// 这样胶囊定位、相机命中、任务条和鼠标命中都还能复用旧的几何语义。
    func currentIslandFrame() -> CGRect {
        let frame = panel.frame
        let scale = model.screenScale
        let bleed = IslandMetrics.surfaceBleed * scale
        let overhang = IslandMetrics.surfaceOverhang * scale
        let visibleHeight = currentSurfaceHeight
        let width = currentSurfaceWidth + bleed * 2
        let maxVisibleHeight = frame.height - overhang
        return CGRect(
            x: frame.midX - width / 2,
            y: frame.minY + (maxVisibleHeight - visibleHeight),
            width: width,
            height: visibleHeight + overhang
        )
    }

    /// 鼠标进出判断用的矩形：固定模式下不能拿整个大面板，要按当前可见岛体算。
    func interactionFrame() -> CGRect {
        IslandFlags.fixedPanel ? currentIslandFrame() : panel.frame
    }

    /// 相机取景框拖出后，岛不再跟鼠标离开而收起。
    func pinForCameraPreview() {
        collapseWork?.cancel()
        collapseWork = nil
        if !model.expanded {
            setExpanded(true)
        }
    }

    /// 岛窗口比可见岛体大一圈（左右 surfaceBleed、顶部 surfaceOverhang）。
    /// 这些透明区域如果照常接收鼠标，就会挡住下方窗口的标题栏——表现为「窗口拖不动」。
    func updateMousePassthrough() {
        let inside = visibleIslandRect().contains(NSEvent.mouseLocation)
        let shouldIgnore = !inside
        guard panel.ignoresMouseEvents != shouldIgnore else { return }
        panel.ignoresMouseEvents = shouldIgnore
    }

    /// 去掉透明外延后的可见矩形，仍然包含四角圆角外的一点点透明区域，可以接受。
    func visibleIslandRect() -> CGRect {
        let frame = IslandFlags.fixedPanel ? currentIslandFrame() : panel.frame
        let scale = model.screenScale
        let bleed = IslandMetrics.surfaceBleed * scale
        let top = frame.maxY - IslandMetrics.surfaceOverhang * scale
        return CGRect(
            x: frame.minX + bleed,
            y: frame.minY,
            width: max(0, frame.width - bleed * 2),
            height: max(0, top - frame.minY)
        )
    }

    func pollPointer() {
        updateMousePassthrough()
        // 提示条显示期间不响应悬停，免得提示还没看完岛就自己收起来；
        // 只有取景框正在被拖出时保持展开，拖出完成后岛仍按正常逻辑收起。
        guard !pinned, !noticeActive,
              !CameraService.shared.previewTearingOff else { return }
        let mouse = NSEvent.mouseLocation
        // 指针没动、也没有待执行的进出动作时直接返回，省掉每秒 25 次的矩形命中。
        if mouse == lastPointer, expandWork == nil, collapseWork == nil { return }
        lastPointer = mouse
        // 展开时用的是展开后的矩形，所以离开展开区域才收起，天然有滞回。
        // 进出都加一点确认时间：扫过边缘不会触发，也不会来回抖。
        let inside = interactionFrame().contains(mouse)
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
                guard self.interactionFrame().contains(NSEvent.mouseLocation) else { return }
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

    func applyTaskActivity(_ tasks: [HarnessTask]) {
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
    var collapsedTaskHeight: CGFloat? {
        guard model.taskActive else { return nil }
        let base = model.taskExtraCount > 0
            ? IslandMetrics.collapsedTaskStackHeight
            : IslandMetrics.collapsedTaskHeight
        return model.topInset + (base - IslandMetrics.referenceBarHeight) * model.screenScale
    }

    /// 任务条只在「收起态 + 有任务 + 没有完成提示」时露出来。
    func syncTaskBar() {
        let scale = model.screenScale
        let collapsed = ScreenGeometry.collapsedFrame(
            screen: ScreenGeometry.targetScreen(),
            extraWidth: (IslandMetrics.collapsedExtraWidth + IslandMetrics.surfaceBleed * 2) * scale,
            height: collapsedTaskHeight,
            topOverhang: IslandMetrics.surfaceOverhang * scale
        )
        let settled: Bool
        if IslandFlags.fixedPanel {
            settled = !model.motionActive && !transition.isRunning
        } else {
            settled = abs(panel.frame.width - collapsed.width) < 1
                && abs(panel.frame.height - collapsed.height) < 1
        }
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
            let targetHeight = collapsedTaskHeight
                ?? (model.topInset + (IslandMetrics.collapsedTaskHeight - IslandMetrics.referenceBarHeight) * scale)
            if IslandFlags.fixedPanel {
                let bodyWidth = collapsed.width - IslandMetrics.surfaceBleed * 2 * scale
                let x = (panel.frame.width - bodyWidth) / 2
                let maxVisibleHeight = panel.frame.height - IslandMetrics.surfaceOverhang * scale
                taskBar.frame = NSRect(
                    x: x,
                    y: maxVisibleHeight - targetHeight + 4 * scale,
                    width: bodyWidth,
                    height: 4 * scale
                )
                taskHit.frame = NSRect(
                    x: x,
                    y: maxVisibleHeight - model.topInset - 18 * scale,
                    width: bodyWidth,
                    height: 18 * scale
                )
            } else {
                taskHit.frame = NSRect(
                    x: IslandMetrics.surfaceBleed * scale,
                    y: targetHeight - model.topInset - 18 * scale,
                    width: collapsed.width - IslandMetrics.surfaceBleed * 2 * scale,
                    height: 18 * scale
                )
            }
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
    func collapsedProgress(for task: HarnessTask) -> Double {
        let actual = task.progress ?? 0
        let elapsed = max(0, Date().timeIntervalSince(taskBarStartedAt))
        let headStart = 0.22 + 0.13 * (1 - exp(-elapsed / 55))
        let creep = 0.22 * (1 - exp(-elapsed / 260))
        return min(0.92, max(actual, headStart + creep))
    }

    /// 任务结束：收起态且底条正在显示时，先把底条补满并变绿，再弹成功提示。
    func handleTaskFinished(_ task: HarnessTask) {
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
    func activeSnapshot(of task: HarnessTask) -> HarnessTask {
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

    func completeTaskBarAnimation(_ task: HarnessTask) {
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
    func finishTiming(for task: HarnessTask) -> (fill: CFTimeInterval, delay: TimeInterval) {
        task.source == .chatgpt ? (0.42, 0.50) : (0.55, 0.72)
    }

    /// 多任务时启动收起态轮播；单任务、展开态、提示条期间都停掉。
    func startTaskCycleIfNeeded() {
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

    func stopTaskCycle() {
        taskCycleTimer?.invalidate()
        taskCycleTimer = nil
    }

    func advanceTaskCycle() {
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
    func openSettings() {
        model.section = .settings
        if !model.expanded {
            setExpanded(true)
        }
    }

    func setExpanded(_ expanded: Bool) {
        guard model.expanded != expanded else { return }
        DebugLog.line("setExpanded \(expanded) section=\(model.section.rawValue)")
        model.expanded = expanded
        // 固定大窗口下没有窗口 frame 变化可用来判断「还在过渡」，先把过渡标记立起来，
        // 让 syncTaskBar 在收起动画一开始就藏掉任务条。
        if IslandFlags.fixedPanel {
            model.motionActive = true
        }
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
        // 展开 / 收起统一交给同一条进度时间轴：岛体、内容、Hero、胶囊同步推进，
        // 中途反向也不跳帧；胶囊的位置与淡出由 animateExpansion 逐帧接管。
        animateExpansion(expanded: expanded)
        if expanded {
            media.refresh()
        }
    }
}
