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
        guard !capsulePeeling, !capsuleRevealing else { return }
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
            capsulePanel.alphaValue = 1
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            capsulePanel.animator().alphaValue = 1
        }
    }

    /// 剥离时岛和胶囊共用的时长；调试变量同时慢放两者。
    var capsulePeelDuration: TimeInterval {
        let slowmo = max(1, ProcessInfo.processInfo.environment["ISLAND_CAPSULE_PEEL_SLOWMO"].flatMap(Double.init) ?? 1)
        return 0.5 * slowmo
    }

    /// 收起时胶囊从岛底浮出的时长；与剥离共用同一个慢放变量。
    var capsuleRevealDuration: TimeInterval {
        let slowmo = max(1, ProcessInfo.processInfo.environment["ISLAND_CAPSULE_PEEL_SLOWMO"].flatMap(Double.init) ?? 1)
        return 0.4 * slowmo
    }

    /// 展开时的退场：把胶囊临时提到岛体之上，像从岛面剥离一样，
    /// 先拉出一点、再下沉缩小、最后淡出；动画结束恢复面板层级。
    @discardableResult
    func peelCapsuleForExpansion() -> Bool {
        guard capsuleVisible, !capsulePeeling, !capsuleRevealing, capsulePanel.isVisible,
              capsuleModel.content != .hidden else { return false }
        capsulePeeling = true
        capsuleVisible = false
        capsulePanel.ignoresMouseEvents = true

        let start = capsulePanel.frame
        // 胶囊始终贴在岛体可见底边下方 8pt：岛向下长高多少，胶囊就被推着下沉多少。
        // 这样胶囊全程都在岛外的桌面上，不会沉进黑色岛体里看不见。
        let expandedIsland = targetFrame(expanded: true, notice: false)
        let targetY = expandedIsland.minY - IslandMetrics.capsuleGap - start.height
        let target = CGRect(x: start.minX, y: targetY, width: start.width, height: start.height).integral
        // 调试：ISLAND_CAPSULE_PEEL_SLOWMO=8 可把 0.5s 的动画拉长到 4s，便于逐帧截图；
        // 同一个时长也传给岛体，二者同步收尾。
        let duration = capsulePeelDuration
        let curve = CAMediaTimingFunction(controlPoints: 0.33, 0.0, 0.2, 1.0)
        DebugLog.line("peel start frame=\(start) target=\(target) duration=\(duration) layer=\(capsuleHost?.layer != nil)")

        // 岛体在展开时会自然盖住胶囊；剥离的这 0.5s 里临时提到岛体上方，
        // 让「从岛里剥出来」看得见，结束后恢复原来的层级。
        let baseLevel = Int(CGWindowLevelForKey(.statusWindow))
        capsulePanel.level = NSWindow.Level(rawValue: baseLevel + 2)
        capsulePanel.orderFrontRegardless()
        capsulePanel.alphaValue = 1

        if let layer = capsuleHost?.layer {
            layer.removeAllAnimations()
            layer.opacity = 1
            layer.transform = CATransform3DIdentity

            // 先被岛带出一点，再轻微缩小、倾斜并向右漂，主动画仍是跟着岛底边一起下沉。
            var settle = CATransform3DScale(CATransform3DIdentity, 0.96, 0.92, 1)
            settle = CATransform3DRotate(settle, -0.030, 0, 0, 1) // 约 1.7°
            settle = CATransform3DTranslate(settle, 2, 0, 0)

            let transform = CAKeyframeAnimation(keyPath: "transform")
            transform.values = [
                NSValue(caTransform3D: CATransform3DIdentity),
                NSValue(caTransform3D: CATransform3DScale(CATransform3DIdentity, 1.025, 1.03, 1)),
                NSValue(caTransform3D: settle),
            ]
            transform.keyTimes = [0, 0.18, 1]
            transform.duration = duration
            transform.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(transform, forKey: "capsulePeelTransform")
            layer.transform = settle

            // 前 55% 保持不透明，让下滑过程看清；随后用缓入缓出淡出，结尾不再突然消失。
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.55, 1]
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "capsulePeelFade")
            layer.opacity = 0
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = curve
            capsulePanel.animator().setFrame(target, display: true)
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.capsulePeeling = false
                self.capsulePanel.orderOut(nil)
                DebugLog.line("peel done frame=\(self.capsulePanel.frame)")
                self.capsulePanel.alphaValue = 0
                self.capsulePanel.level = NSWindow.Level(rawValue: baseLevel)
                self.capsuleHost?.layer?.removeAllAnimations()
                self.capsuleHost?.layer?.opacity = 1
                self.capsuleHost?.layer?.transform = CATransform3DIdentity
                // 剥离途中如果用户已经把岛收起，补一次正常展示。
                if !self.model.expanded, !self.noticeActive,
                   self.capsuleModel.content != .hidden {
                    self.updateCapsulePresentation(animated: true)
                }
            }
        }
        return true
    }

    /// 收起时的入场：胶囊先藏在展开岛底（顶部伸进岛体 12pt，由岛体盖住），
    /// 岛缩回时把它一起带出来，边浮边淡入到收起位置下方。
    /// 返回 true 表示由它接管胶囊的 frame/alpha。
    @discardableResult
    func revealCapsuleOnCollapse() -> Bool {
        guard !capsulePeeling, !capsuleRevealing, !noticeActive,
              capsuleModel.content != .hidden else { return false }

        let screen = ScreenGeometry.targetScreen()
        let expandedIsland = panel.frame
        let collapsedIsland = targetFrame(expanded: false, notice: false)
        let target = Self.capsuleFrame(below: collapsedIsland, screen: screen)
        let overlap = min(12, target.height / 2)
        let start = CGRect(
            x: target.minX,
            y: expandedIsland.minY - target.height + overlap,
            width: target.width,
            height: target.height
        ).integral

        capsulePanel.setFrame(start, display: true)
        capsulePanel.alphaValue = 0
        capsulePanel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)))
        capsulePanel.ignoresMouseEvents = true
        capsulePanel.orderFrontRegardless()
        capsuleVisible = true
        capsuleRevealing = true
        DebugLog.line("reveal start frame=\(start) target=\(target) duration=\(capsuleRevealDuration)")

        let curve = CAMediaTimingFunction(controlPoints: 0.33, 0.0, 0.2, 1.0)
        if let host = capsuleHost {
            host.wantsLayer = true
            host.layer?.removeAllAnimations()
            let initial = CATransform3DScale(
                CATransform3DRotate(CATransform3DIdentity, -0.015, 0, 0, 1),
                0.97, 0.94, 1
            )
            host.layer?.transform = initial
            let settle = CABasicAnimation(keyPath: "transform")
            settle.fromValue = NSValue(caTransform3D: initial)
            settle.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            settle.duration = capsuleRevealDuration
            settle.timingFunction = curve
            settle.fillMode = .forwards
            settle.isRemovedOnCompletion = false
            host.layer?.add(settle, forKey: "capsule.reveal.transform")
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = capsuleRevealDuration
            context.timingFunction = curve
            capsulePanel.animator().setFrame(target, display: true)
            capsulePanel.animator().alphaValue = 1
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.capsuleRevealing = false
                DebugLog.line("reveal done frame=\(self.capsulePanel.frame)")
                self.capsulePanel.alphaValue = 1
                self.capsuleHost?.layer?.removeAllAnimations()
                self.capsuleHost?.layer?.opacity = 1
                self.capsuleHost?.layer?.transform = CATransform3DIdentity
                // 途中又被展开、提示出现或内容消失，交回常规显隐。
                if self.model.expanded || self.noticeActive
                    || self.capsuleModel.content == .hidden {
                    self.updateCapsulePresentation(animated: true)
                } else {
                    self.updateCapsulePresentation(animated: false)
                }
            }
        })
        return true
    }

    func hideCapsule(animated: Bool) {
        guard !capsulePeeling, !capsuleRevealing else { return }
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
        updateCapsulePresentation(animated: false)
    }
}
