import AppKit
import Combine
import SwiftUI
import QuartzCore

@MainActor
extension IslandWindowController {
    // MARK: - 任务完成提示（画在岛里）

    /// 收起态/任务条上点的那条会话：跳到 DSH 里对应的会话。
    func openDisplayedTask() {
        // 锁定收起态吞掉单击：任务行只展示进度，不再作为跳转入口。
        guard !model.locked else { return }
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
        // 开关关着时不展示任何任务完成提示；充电提醒走 .charge，不受它影响。
        guard kind != .task || model.taskProgressEnabled else { return }
        // 提示条要借用展开宽度，不再和进场展开遮罩叠在一起。
        cancelArrivalReveal()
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
            dismissUnlockPrompt()
            syncTaskBar()
            // 已经展开时保持展开尺寸，只把提示压在内容上方；收起时才临时借用展开宽度
            animateFrame(expanded: model.expanded, notice: !model.expanded)
        }
        updateCapsulePresentation(animated: true)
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

    func hideNotice() {
        guard noticeActive else { return }
        noticeWork?.cancel()
        noticeWork = nil
        noticeActive = false
        model.notice = nil
        animateFrame(expanded: model.expanded, notice: false)
        // 等提示的淡出动画走完再恢复任务条，避免两行文字短暂叠在一起。
        DispatchQueue.main.asyncAfter(
            deadline: .now() + IslandMetrics.motionDuration(expanded: model.expanded)
        ) { [weak self] in
            guard let self, !self.noticeActive, self.model.notice == nil else { return }
            self.syncTaskBar()
            self.updateCapsulePresentation(animated: true)
            self.flushPendingNotificationsIfPossible()
        }
    }

    /// 岛的目标尺寸：提示态借用展开宽度，高度只留 topInset + 提示条。
    func targetFrame(expanded: Bool, notice: Bool) -> CGRect {
        let screen = ScreenGeometry.targetScreen()
        let scale = model.screenScale
        if notice && !expanded {
            return ScreenGeometry.expandedFrame(
                screen: screen,
                width: IslandMetrics.expandedWindowWidth * scale,
                height: model.topInset + Self.noticeHeight * scale,
                topOverhang: IslandMetrics.surfaceOverhang * scale
            )
        }
        return expanded
            ? ScreenGeometry.expandedFrame(
                screen: screen,
                width: IslandMetrics.expandedWindowWidth * scale,
                height: model.topInset + model.contentHeight * scale,
                topOverhang: IslandMetrics.surfaceOverhang * scale
            )
            : ScreenGeometry.collapsedFrame(
                screen: screen,
                extraWidth: (IslandMetrics.collapsedExtraWidth + IslandMetrics.surfaceBleed * 2) * scale,
                height: collapsedTaskHeight,
                topOverhang: IslandMetrics.surfaceOverhang * scale
            )
    }

    /// 展开慢一点、收得快一点，都是先快后缓的缓出。
    func animateFrame(expanded: Bool, notice: Bool, durationOverride: TimeInterval? = nil) {
        if arrivalActive, !expanded, !notice {
            // 进场遮罩按当前窗口几何绘制；收起态高度变化（例如任务条出现）先排队，
            // 等进场动画结束后再动画改窗口，避免遮罩和窗口错位或把进场动画打断。
            arrivalDeferredFrameUpdate = true
            return
        }
        // 窗口尺寸变化前先收掉进场遮罩，避免遮罩几何和新的窗口高度错位。
        cancelArrivalReveal()
        // 内容高度 / 提示条自己的 frame 动画开始前，先把展开收起过渡收口到目标状态，
        // 避免两条 NSAnimationContext 同时改同一个窗口。
        transition.finishImmediately()
        let target = targetFrame(expanded: expanded, notice: notice)
        let duration: TimeInterval = durationOverride ?? IslandMetrics.motionDuration(expanded: expanded)
        let curve = CAMediaTimingFunction(controlPoints: 0.33, 0.0, 0.2, 1.0)
        let radius = expanded ? IslandMetrics.expandedCorner : IslandMetrics.collapsedCorner
        let scale = model.screenScale
        let screen = ScreenGeometry.targetScreen()
        if !expanded, !notice, capsuleVisible {
            let capsuleTarget = Self.capsuleFrame(below: target, screen: screen)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = curve
                capsulePanel.animator().setFrame(capsuleTarget, display: true)
            }
        }

        if IslandFlags.fixedPanel {
            // 窗口尺寸固定不动：提示条 / 任务条 / 内容高度变化时，形状由 SwiftUI
            // 按 model 的变化自己补间；这里只收口鼠标穿透与任务条状态。
            updateMousePassthrough()
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
                guard let self else { return }
                self.syncTaskBar()
                self.updateMousePassthrough()
            }
            return
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(curve)
        container.layer?.cornerRadius = radius * scale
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

    /// 展开 / 收起：窗口 frame、Hero 位置、展开内容淡入、下方胶囊位置全部由同一条
    /// progress 时间轴驱动；动画中途反向时从当前帧和进度接着走。
    func animateExpansion(expanded: Bool) {
        let target = targetFrame(expanded: expanded, notice: noticeActive)
        let current = IslandFlags.fixedPanel ? currentIslandFrame() : panel.frame
        let targetProgress: CGFloat = expanded ? 1 : 0
        let baseDuration: TimeInterval = IslandMetrics.motionDuration(expanded: expanded)
        let slowmo = max(
            1,
            (ProcessInfo.processInfo.environment["ISLAND_MOTION_SLOWMO"]
                ?? ProcessInfo.processInfo.environment["ISLAND_CAPSULE_PEEL_SLOWMO"])
                .flatMap(Double.init) ?? 1
        )
        model.motionActive = true
        transition.onFrame = { [weak self] frame in
            guard let self else { return }
            if !IslandFlags.fixedPanel {
                self.panel.setFrame(frame, display: false)
            }
            self.updateMousePassthrough()
        }
        transition.onProgress = { [weak self] progress in
            self?.updateCapsuleForTransition(progress: progress)
        }
        transition.onFinish = { [weak self] in
            guard let self else { return }
            if !IslandFlags.fixedPanel {
                self.panel.setFrame(target, display: false)
            }
            self.model.motionActive = false
            self.syncTaskBar()
            self.updateCapsulePresentation(animated: false)
            self.suppressCapsuleTransition = false
            self.updateMousePassthrough()
            DebugLog.line("expand done expanded=\(expanded) frame=\(self.panel.frame)")
        }
        transition.start(
            fromFrame: current,
            fromProgress: transition.progress,
            toFrame: target,
            toProgress: targetProgress,
            duration: baseDuration * slowmo
        )
        DebugLog.line("expand start expanded=\(expanded) frame=\(current) -> \(target) slowmo=\(slowmo)")
    }
}
