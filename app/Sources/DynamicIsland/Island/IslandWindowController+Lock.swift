import AppKit
import QuartzCore
import SwiftUI

/// 顶栏锁定与收起态解锁手势。
/// 锁定后收起态不再响应悬停；点击右耳的锁，或双击 / 双指点击岛体，才唤出解除锁定胶囊。
@MainActor
extension IslandWindowController {
    // MARK: - 顶栏锁定按钮

    /// 导航栏的锁定键：未锁定时点击立即上锁并收起；已锁定时只唤出解除入口，不直接解锁。
    func toggleLockFromNavigation() {
        if model.locked {
            showUnlockPrompt()
            return
        }
        // A notification owns the pinned expanded frame. Dismiss it before
        // locking; otherwise the panel collapses while its overlay stays alive.
        if model.notificationVisible {
            dismissNotificationQueue(reason: "lock")
        }
        model.locked = true
        expandWork?.cancel()
        expandWork = nil
        DebugLog.line("lock engaged")
        if model.expanded {
            setExpanded(false)
        }
    }

    // MARK: - 解除锁定胶囊

    private func makeUnlockPromptIfNeeded() {
        guard unlockPanel == nil else { return }
        let prompt = CapsulePanel(contentRect: .zero)
        prompt.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        prompt.ignoresMouseEvents = false
        let host = NSHostingView(
            rootView: UnlockPromptView(model: model) { [weak self] in
                self?.unlockIsland()
            }
        )
        host.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        prompt.contentView = host
        unlockHost = host
        unlockPanel = prompt
    }

    private func unlockPromptFrame() -> CGRect {
        let scale = model.screenScale
        let island = targetFrame(expanded: false, notice: false)
        let size = CGSize(
            width: UnlockPromptView.designSize.width * scale,
            height: UnlockPromptView.designSize.height * scale
        )
        return CGRect(
            x: island.midX - size.width / 2,
            y: island.minY - IslandMetrics.capsuleGap * scale - size.height,
            width: size.width,
            height: size.height
        ).integral
    }

    func positionUnlockPrompt() {
        guard let panel = unlockPanel, model.unlockPromptVisible else { return }
        let target = unlockPromptFrame()
        guard panel.frame != target else { return }
        panel.setFrame(target, display: true)
    }

    /// 在岛下方显示「已锁定 / 解除锁定」胶囊，岛体保持收起。
    func showUnlockPrompt() {
        guard model.locked, !model.expanded, !model.motionActive, !arrivalActive else { return }
        makeUnlockPromptIfNeeded()
        guard let panel = unlockPanel else { return }
        positionUnlockPrompt()
        let wasVisible = model.unlockPromptVisible && panel.isVisible
        model.unlockPromptVisible = true
        panel.ignoresMouseEvents = false
        panel.setFrame(unlockPromptFrame(), display: false)
        if !wasVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
            DebugLog.line("unlock prompt shown")
            // 解锁胶囊占用岛下位置时，歌词 / 链接胶囊先退场，避免两块浮层重叠。
            updateCapsulePresentation(animated: true)
        } else {
            panel.orderFrontRegardless()
        }
    }

    func dismissUnlockPrompt(animated: Bool = true) {
        let wasVisible = model.unlockPromptVisible || (unlockPanel?.isVisible ?? false)
        model.unlockPromptVisible = false
        guard let panel = unlockPanel else {
            if wasVisible { updateCapsulePresentation(animated: animated) }
            return
        }
        let finish: () -> Void = { [weak self, weak panel] in
            guard let self, let panel, !self.model.unlockPromptVisible else { return }
            panel.orderOut(nil)
            panel.alphaValue = 0
        }
        if wasVisible, animated, panel.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
            } completionHandler: {
                finish()
            }
        } else {
            finish()
        }
        if wasVisible {
            DebugLog.line("unlock prompt hidden")
            updateCapsulePresentation(animated: animated)
        }
    }

    /// 点击「解除锁定」：只解除锁定，不直接展开；之后恢复正常的悬停展开。
    func unlockIsland() {
        guard model.locked else { return }
        model.locked = false
        DebugLog.line("lock released")
        dismissUnlockPrompt()
        // Messages deferred by charging/task notices may have arrived just
        // before locking. Unlocking is also a chance to deliver that queue.
        flushPendingNotificationsIfPossible()
    }

    // MARK: - 收起态手势

    func installLockMonitors() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            guard let self else { return event }
            return self.handleLockPointerEvent(event, canSwallow: true) ? nil : event
        }) {
            lockEventMonitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            guard let self else { return }
            MainActor.assumeIsolated {
                _ = self.handleLockPointerEvent(event, canSwallow: false)
            }
        }) {
            lockEventMonitors.append(global)
        }
        DebugLog.line("lock monitors ready count=\(lockEventMonitors.count)")
    }

    /// 返回 true 表示这次本地鼠标事件已被锁定逻辑消费，不再交给下方的 SwiftUI / 拖拽视图。
    private func handleLockPointerEvent(_ event: NSEvent, canSwallow: Bool) -> Bool {
        guard !model.expanded, !model.motionActive, !arrivalActive else { return false }
        guard event.type == .leftMouseDown || event.type == .rightMouseDown else { return false }
        let point = NSEvent.mouseLocation
        let insideIsland = visibleIslandRect().contains(point)

        if model.locked, insideIsland {
            let isSecondary = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            let isDoubleClick = event.type == .leftMouseDown && event.clickCount >= 2
            let isLockClick = event.type == .leftMouseDown && !isSecondary
                && collapsedLockBadgeRect()?.contains(point) == true
            if isSecondary || isDoubleClick || isLockClick {
                // 第一下单击已经在这里被吞掉；第二下仍是同一次双击，不能把刚出现的解锁胶囊当成外部点击关掉。
                showUnlockPrompt()
                return canSwallow
            }
            if event.type == .leftMouseDown {
                // 锁定时单击岛体不触发任务跳转、拖拽或任何展开动作。
                return canSwallow
            }
            return false
        }

        guard model.unlockPromptVisible, let panel = unlockPanel else { return false }
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            if panel.frame.contains(point) {
                unlockIsland()
                return canSwallow
            }
            dismissUnlockPrompt()
        }
        return false
    }

    /// 收起态右耳锁徽标的点击范围：右耳正中，比 24pt 圆徽标略放宽，方便点中。
    private func collapsedLockBadgeRect() -> CGRect? {
        guard model.locked, !model.expanded, model.notice == nil,
              !PowerService.shared.showsCharging else { return nil }
        let scale = model.screenScale
        let visible = visibleIslandRect()
        let centerX = visible.maxX - (IslandMetrics.collapsedExtraWidth / 4) * scale
        // 与锁图标绘制中心一致：相对刘海中线上移 2.5pt（设计坐标）。
        let centerY = visible.maxY - (IslandMetrics.referenceBarHeight / 2 + 2.5) * scale
        let radius: CGFloat = 18 * scale
        return CGRect(
            x: centerX - radius,
            y: centerY - radius,
            width: radius * 2,
            height: radius * 2
        )
    }
}
