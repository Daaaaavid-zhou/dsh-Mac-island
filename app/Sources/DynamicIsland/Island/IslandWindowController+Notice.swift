import AppKit
import Combine
import SwiftUI
import QuartzCore

@MainActor
extension IslandWindowController {
    // MARK: - 任务完成提示（画在岛里）

    /// 收起态/任务条上点的那条会话：跳到 DSH 里对应的会话。
    func openDisplayedTask() {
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
        noticeActive = false
        model.notice = nil
        animateFrame(expanded: model.expanded, notice: false)
        // 等提示的淡出动画走完再恢复任务条，避免两行文字短暂叠在一起。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
            guard let self, !self.noticeActive, self.model.notice == nil else { return }
            self.syncTaskBar()
            self.updateCapsulePresentation(animated: true)
        }
    }

    /// 岛的目标尺寸：提示态借用展开宽度，高度只留 topInset + 提示条。
    func targetFrame(expanded: Bool, notice: Bool) -> CGRect {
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
    /// durationOverride 用于胶囊剥离：把岛体也拉到胶囊的时长，避免胶囊先停、岛还在长。
    func animateFrame(expanded: Bool, notice: Bool, durationOverride: TimeInterval? = nil) {
        let target = targetFrame(expanded: expanded, notice: notice)
        let duration: TimeInterval = durationOverride ?? (expanded ? 0.36 : 0.24)
        let curve = CAMediaTimingFunction(controlPoints: 0.33, 0.0, 0.2, 1.0)
        let radius = expanded ? IslandMetrics.expandedCorner : IslandMetrics.collapsedCorner
        let screen = ScreenGeometry.targetScreen()
        if !expanded, !notice, capsuleVisible, !capsuleRevealing {
            let capsuleTarget = Self.capsuleFrame(below: target, screen: screen)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = curve
                capsulePanel.animator().setFrame(capsuleTarget, display: true)
            }
        }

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
}
