import AppKit
import Combine
import Foundation
import QuartzCore
import SwiftUI

@MainActor
extension IslandWindowController {
    // MARK: - 锁屏回桌面的收起态进场动画

    private static let arrivalTinyTransform = CATransform3DMakeScale(0.001, 0.001, 1)
    private static let arrivalCurve = CAMediaTimingFunction(controlPoints: 0.33, 0.0, 0.2, 1.0)

    private static func arrivalAnimation(
        from: CATransform3D,
        to: CATransform3D,
        duration: CFTimeInterval
    ) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = NSValue(caTransform3D: from)
        animation.toValue = NSValue(caTransform3D: to)
        animation.duration = duration
        animation.timingFunction = arrivalCurve
        animation.isRemovedOnCompletion = true
        return animation
    }

    private static func arrivalScale(of transform: CATransform3D) -> CGFloat {
        sqrt(transform.m11 * transform.m11 + transform.m12 * transform.m12)
    }

    /// 在 container 的坐标系里拼出收起态完整形状（含 bleed 与顶部外延），
    /// 锚点取物理屏幕刘海中心：屏幕水平中心 + 顶部刘海高度的一半。
    private func arrivalMaskGeometry() -> (path: CGPath, bounds: CGRect, anchor: CGPoint, position: CGPoint)? {
        let scale = model.screenScale
        let width = container.bounds.width
        let height = container.bounds.height
        guard width > 0, height > 0 else { return nil }

        let collapsedBodyWidth = model.notice != nil
            ? IslandMetrics.expandedWidth
            : model.designNotchWidth + IslandMetrics.collapsedExtraWidth
        let shapeWindowWidth = collapsedBodyWidth + IslandMetrics.surfaceBleed * 2
        let designWindowWidth = width / scale
        let xOffset = (designWindowWidth - shapeWindowWidth) / 2

        let collapsedHeight: CGFloat
        if model.notice != nil {
            collapsedHeight = model.designTopInset + IslandMetrics.noticeHeight
        } else if model.showsCollapsedTasks && !PowerService.shared.showsCharging {
            let base = model.taskExtraCount > 0
                ? IslandMetrics.collapsedTaskStackHeight
                : IslandMetrics.collapsedTaskHeight
            collapsedHeight = model.designTopInset + base - IslandMetrics.referenceBarHeight
        } else {
            collapsedHeight = model.designTopInset
        }

        // 进场遮罩也必须与静止后的轮廓一致：普通 / AI 任务收起态用随屏幕缩放的有效底角，
        // 只有提示条仍是完整的设计半径 26pt。
        let bottomRadius = model.notice != nil
            ? IslandMetrics.collapsedCorner
            : model.collapsedCornerRadius
        let shape = IslandSurfaceShape(
            bottomRadius: bottomRadius,
            surfaceBleed: IslandMetrics.surfaceBleed
        )
        let designRect = CGRect(x: 0, y: 0, width: shapeWindowWidth, height: collapsedHeight)
        let designPath = shape.path(in: designRect).cgPath
        let topY = height - IslandMetrics.surfaceOverhang * scale
        var transform = CGAffineTransform(
            a: scale, b: 0,
            c: 0, d: -scale,
            tx: xOffset * scale, ty: topY
        )
        guard let path = designPath.copy(using: &transform) else { return nil }

        let notchCenter = CGPoint(x: width / 2, y: topY - model.topInset / 2)
        let bounds = CGRect(origin: .zero, size: CGSize(width: width, height: height))
        let anchor = CGPoint(x: notchCenter.x / width, y: notchCenter.y / height)
        return (path, bounds, anchor, notchCenter)
    }

    private func installArrivalMask(initialTransform: CATransform3D) -> CAShapeLayer? {
        guard let geometry = arrivalMaskGeometry(), let layer = container.layer else { return nil }
        let mask = CAShapeLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.bounds = geometry.bounds
        mask.anchorPoint = geometry.anchor
        mask.position = geometry.position
        mask.path = geometry.path
        mask.fillColor = NSColor.white.cgColor
        mask.backgroundColor = NSColor.clear.cgColor
        mask.transform = initialTransform
        layer.mask = mask
        CATransaction.commit()
        return mask
    }

    private func ensureArrivalMask(startingHidden: Bool) -> CAShapeLayer? {
        if let mask = arrivalMaskLayer { return mask }
        let mask = installArrivalMask(
            initialTransform: startingHidden ? Self.arrivalTinyTransform : CATransform3DIdentity
        )
        arrivalMaskLayer = mask
        return mask
    }

    /// 启动时先把遮罩立起来（缩到刘海中心），再开始拉开，避免第一帧露出完整岛体。
    func prepareInitialArrival() {
        guard ProcessInfo.processInfo.environment["ISLAND_ARRIVAL"] != "0" else { return }
        arrivalActive = true
        arrivalMaskLayer = installArrivalMask(initialTransform: Self.arrivalTinyTransform)
        if arrivalMaskLayer == nil {
            arrivalActive = false
        }
    }

    func beginArrivalOnLaunch() {
        guard ProcessInfo.processInfo.environment["ISLAND_ARRIVAL"] != "0" else {
            cancelArrivalReveal()
            return
        }
        if !startArrivalReveal(reason: "launch") {
            cancelArrivalReveal()
        }
    }

    @discardableResult
    func startArrivalReveal(reason: String) -> Bool {
        guard !model.expanded, !noticeActive, !transition.isRunning else { return false }
        guard arrivalDirection != 1 else { return false }
        guard let mask = ensureArrivalMask(startingHidden: true) else { return false }

        arrivalGeneration += 1
        let generation = arrivalGeneration
        arrivalCompletionWork?.cancel()
        arrivalActive = true
        arrivalDirection = 1
        arrivalDeferredFrameUpdate = false
        lastArrivalTrigger = Date()
        hideCapsule(animated: false)

        let current = mask.presentation()?.transform ?? mask.transform
        mask.removeAnimation(forKey: "arrival")
        mask.transform = CATransform3DIdentity
        mask.add(
            Self.arrivalAnimation(
                from: current,
                to: CATransform3DIdentity,
                duration: IslandMetrics.arrivalRevealDuration
            ),
            forKey: "arrival"
        )

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.arrivalGeneration == generation else { return }
                self.finishArrivalReveal()
            }
        }
        arrivalCompletionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + IslandMetrics.arrivalRevealDuration, execute: work)
        DebugLog.line("arrival start reason=\(reason)")
        return true
    }

    @discardableResult
    func startArrivalRetreat(reason: String) -> Bool {
        guard !model.expanded, !noticeActive, !transition.isRunning else { return false }
        guard arrivalDirection != -1 else { return false }
        guard let mask = ensureArrivalMask(startingHidden: false) else { return false }

        let current = mask.presentation()?.transform ?? mask.transform
        guard Self.arrivalScale(of: current) > 0.01 else {
            arrivalActive = true
            arrivalDirection = 0
            return false
        }

        arrivalGeneration += 1
        let generation = arrivalGeneration
        arrivalCompletionWork?.cancel()
        arrivalActive = true
        arrivalDirection = -1
        arrivalDeferredFrameUpdate = false
        lastArrivalTrigger = .distantPast
        hideCapsule(animated: false)

        mask.removeAnimation(forKey: "arrival")
        mask.transform = Self.arrivalTinyTransform
        mask.add(
            Self.arrivalAnimation(
                from: current,
                to: Self.arrivalTinyTransform,
                duration: IslandMetrics.arrivalRetreatDuration
            ),
            forKey: "arrival"
        )

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.arrivalGeneration == generation else { return }
                self.finishArrivalRetreat()
            }
        }
        arrivalCompletionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + IslandMetrics.arrivalRetreatDuration, execute: work)
        DebugLog.line("arrival retreat reason=\(reason)")
        return true
    }

    func cancelArrivalReveal() {
        arrivalGeneration += 1
        arrivalCompletionWork?.cancel()
        arrivalCompletionWork = nil
        arrivalDirection = 0
        arrivalDeferredFrameUpdate = false
        if arrivalMaskLayer != nil || container.layer?.mask != nil {
            arrivalMaskLayer?.removeAnimation(forKey: "arrival")
            arrivalMaskLayer = nil
            container.layer?.mask = nil
        }
        arrivalActive = false
    }

    func finishArrivalReveal() {
        guard arrivalActive, arrivalDirection == 1 else { return }
        arrivalCompletionWork = nil
        arrivalDirection = 0
        arrivalActive = false
        arrivalMaskLayer?.removeAnimation(forKey: "arrival")
        arrivalMaskLayer = nil
        container.layer?.mask = nil
        updateCapsulePresentation(animated: true)
        syncTaskBar()
        updateMousePassthrough()
        DebugLog.line("arrival done")
        if arrivalDeferredFrameUpdate {
            arrivalDeferredFrameUpdate = false
            animateFrame(expanded: model.expanded, notice: noticeActive)
        }
        flushPendingNotificationsIfPossible()
    }

    func finishArrivalRetreat() {
        guard arrivalActive, arrivalDirection == -1 else { return }
        arrivalCompletionWork = nil
        arrivalDirection = 0
        // 保留缩小后的遮罩，锁屏过渡期间不露出完整岛体；等下次解锁再反向拉开。
        arrivalMaskLayer?.removeAnimation(forKey: "arrival")
        arrivalMaskLayer?.transform = Self.arrivalTinyTransform
        updateMousePassthrough()
        DebugLog.line("arrival retracted")
    }

    func handleScreenUnlocked() {
        guard ProcessInfo.processInfo.environment["ISLAND_ARRIVAL"] != "0" else { return }
        guard !model.expanded, !noticeActive, !transition.isRunning else { return }
        guard Date().timeIntervalSince(lastArrivalTrigger) > 0.9 else { return }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        startArrivalReveal(reason: "unlock")
    }

    func handleScreenLocked() {
        guard ProcessInfo.processInfo.environment["ISLAND_ARRIVAL"] != "0" else { return }
        guard !model.expanded, !noticeActive, !transition.isRunning else { return }
        startArrivalRetreat(reason: "lock")
    }

    func installArrivalObservers() {
        let distributed = DistributedNotificationCenter.default()
        arrivalUnlockObserver = distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleScreenUnlocked() }
        }
        arrivalLockObserver = distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleScreenLocked() }
        }
        arrivalSessionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleScreenUnlocked() }
        }
    }
}
