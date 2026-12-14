import AppKit
import Combine
import SwiftUI
import QuartzCore

@MainActor
extension IslandWindowController {
    // MARK: - 收起态独立胶囊

    /// 胶囊贴着收起态岛底边、留固定空隙；宽度与岛体一致，高度比岛体薄。
    static func capsuleFrame(below island: CGRect, screen: NSScreen) -> CGRect {
        let height = min(IslandMetrics.capsuleHeight, ScreenGeometry.barHeight(screen))
        let width = island.width - IslandMetrics.surfaceBleed * 2
        return CGRect(
            x: island.midX - width / 2,
            y: island.minY - IslandMetrics.capsuleGap - height,
            width: width,
            height: height
        ).integral
    }

    func updateCapsulePresentation(animated: Bool) {
        guard !model.motionActive else { return }
        let shouldShow = !model.expanded && !noticeActive && capsuleModel.content != .hidden
        guard shouldShow, panel.isVisible else {
            hideCapsule(animated: animated)
            return
        }

        let screen = ScreenGeometry.targetScreen()
        let island = targetFrame(expanded: false, notice: false)
        let target = Self.capsuleFrame(below: island, screen: screen)
        let isLink: Bool
        if case .link = capsuleModel.content { isLink = true } else { isLink = false }
        capsulePanel.ignoresMouseEvents = !isLink
        capsulePanel.setFrame(target, display: false)

        if !capsuleVisible {
            capsuleVisible = true
            capsuleHost?.layer?.removeAllAnimations()
            capsuleHost?.layer?.opacity = 1
            capsuleHost?.layer?.transform = CATransform3DIdentity
            capsulePanel.alphaValue = animated ? 0 : 1
            capsulePanel.orderFrontRegardless()
        }

        guard animated else {
            capsuleHost?.layer?.removeAllAnimations()
            capsuleHost?.layer?.opacity = 1
            capsuleHost?.layer?.transform = CATransform3DIdentity
            capsulePanel.alphaValue = 1
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            capsulePanel.animator().alphaValue = 1
        }
    }

    /// 展开 / 收起过渡期间：胶囊始终贴着当前岛体可见底边下方，
    /// 位置、透明度、缩放都由同一条 progress 驱动，不再单独跑一套 CA 动画。
    /// 展开时被岛底推着下沉并淡出，收起时跟着岛底浮上来并淡入。
    func updateCapsuleForTransition(progress rawProgress: CGFloat) {
        let shouldShow = !noticeActive && capsuleModel.content != .hidden
        guard shouldShow, panel.isVisible else {
            capsulePanel.orderOut(nil)
            capsuleVisible = false
            capsulePanel.alphaValue = 0
            capsuleHost?.layer?.removeAllAnimations()
            capsuleHost?.layer?.opacity = 1
            capsuleHost?.layer?.transform = CATransform3DIdentity
            return
        }

        let progress = min(1, max(0, rawProgress))
        let screen = ScreenGeometry.targetScreen()
        let height = min(IslandMetrics.capsuleHeight, ScreenGeometry.barHeight(screen))
        let width = model.notchWidth + IslandMetrics.collapsedExtraWidth
        let island = panel.frame
        let frame = CGRect(
            x: island.midX - width / 2,
            y: island.minY - IslandMetrics.capsuleGap - height,
            width: width,
            height: height
        )
        capsulePanel.setFrame(frame, display: false)
        capsulePanel.ignoresMouseEvents = true
        if !capsuleVisible || !capsulePanel.isVisible {
            capsuleVisible = true
            capsulePanel.orderFrontRegardless()
        }

        // 前 55% 保持不透明，之后缓入缓出淡出；收起时反向自然淡入。
        let fade: CGFloat
        if progress <= 0.55 {
            fade = 1
        } else {
            let t = (progress - 0.55) / 0.45
            let eased = t * t * (3 - 2 * t)
            fade = 1 - eased
        }
        capsulePanel.alphaValue = fade

        // 与旧剥离动画一致的轻微「先顶一下再缩小」：0.18 处略微放大，随后收到 0.96/0.92。
        let pop = sin(min(1, progress / 0.18) * .pi / 2) * (1 - progress) * 0.025
        var transform = CATransform3DScale(
            CATransform3DIdentity,
            1 - 0.04 * progress + pop,
            1 - 0.08 * progress + pop,
            1
        )
        transform = CATransform3DRotate(transform, -0.03 * progress, 0, 0, 1)
        transform = CATransform3DTranslate(transform, 2 * progress, 0, 0)
        if let layer = capsuleHost?.layer {
            layer.removeAllAnimations()
            layer.opacity = 1
            layer.transform = transform
        }
    }

    func hideCapsule(animated: Bool) {
        let wasVisible = capsuleVisible || capsulePanel.isVisible
        capsuleVisible = false
        capsulePanel.ignoresMouseEvents = true
        guard wasVisible else { return }

        let finish: () -> Void = { [weak self] in
            _ = Task { @MainActor in
                guard let self, !self.capsuleVisible else { return }
                self.capsulePanel.orderOut(nil)
                self.capsulePanel.alphaValue = 0
            }
        }
        guard animated, capsulePanel.isVisible else {
            finish()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            capsulePanel.animator().alphaValue = 0
        } completionHandler: {
            finish()
        }
    }

    /// 导航里的隔空投送：先选文件，再交给系统分享面板。
    func pickFilesAndAirDrop() {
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
    func sendViaAirDrop(_ urls: [URL]) {
        let items: [NSItemProvider] = urls.compactMap { NSItemProvider(contentsOf: $0) }
        guard let service = NSSharingService(named: .sendViaAirDrop) else {
            for url in urls { NSWorkspace.shared.open(url) }
            return
        }
        service.perform(withItems: items)
    }

    func screenChanged() {
        model.topInset = ScreenGeometry.barHeight(ScreenGeometry.targetScreen())
        model.notchWidth = ScreenGeometry.layoutNotchWidth(ScreenGeometry.targetScreen())
        let target = targetFrame(expanded: model.expanded, notice: noticeActive)
        if transition.isRunning {
            transition.snap(to: target, progress: model.expanded ? 1 : 0)
            model.motionActive = false
        }
        panel.setFrame(target, display: true)
        updateCapsulePresentation(animated: false)
    }
}
