import AppKit
import QuartzCore

/// 收起态最下方的细进度条：蓝条 + 末端白色渐变光 + 小方块。
/// 直接用 AppKit 子视图叠在 SwiftUI 宿主之上，避免底部区域的渲染问题。
final class CollapsedTaskBarView: NSView {
    private let track = CALayer()
    private let fill = CALayer()
    private let spill = CAGradientLayer()
    private let glow = CALayer()
    /// 装 fill / spill / glow 的容器。
    private let segment = CALayer()
    private let inset: CGFloat = 0
    private let maskLayer = CAShapeLayer()
    private let normalColor = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1)
    private let successColor = NSColor(calibratedRed: 0.30, green: 0.85, blue: 0.52, alpha: 1)
    var onClick: (() -> Void)?
    /// 与岛画布一致的等比缩放系数。
    var designScale: CGFloat = 1 {
        didSet {
            guard oldValue != designScale else { return }
            applyDesignScale()
            needsLayout = true
        }
    }

    private var barHeight: CGFloat { 4 * designScale }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        maskLayer.fillColor = NSColor.black.cgColor
        layer?.mask = maskLayer

        track.backgroundColor = NSColor.clear.cgColor
        fill.backgroundColor = normalColor.cgColor
        spill.colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.9).cgColor]
        spill.startPoint = CGPoint(x: 0, y: 0.5)
        spill.endPoint = CGPoint(x: 1, y: 0.5)
        // 渐变本身是矩形，裁成小胶囊，避免条尾露出直角。
        spill.masksToBounds = true
        glow.backgroundColor = NSColor.white.withAlphaComponent(0.96).cgColor
        glow.shadowColor = NSColor.white.cgColor
        glow.shadowOpacity = 0.6
        glow.shadowOffset = .zero
        applyDesignScale()

        layer?.addSublayer(track)
        layer?.addSublayer(segment)
        segment.addSublayer(fill)
        segment.addSublayer(spill)
        segment.addSublayer(glow)
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func applyDesignScale() {
        let scale = max(0.1, designScale)
        track.cornerRadius = 2 * scale
        fill.cornerRadius = 1.5 * scale
        spill.cornerRadius = 1.5 * scale
        glow.shadowRadius = 3 * scale
    }

    func update(progress: Double?, running: Bool, animated: Bool = false, duration: CFTimeInterval = 0.32) {
        self.progress = progress
        self.running = running
        needsLayout = true
        layoutBar(animated: animated, duration: duration)
    }

    private var progress: Double?
    private var running = false
    private var liveDotWidth: CGFloat = 0
    private var liveTrackWidth: CGFloat = 0
    private let liveAnimationKey = "liveDot"

    override func layout() {
        super.layout()
        updateMask()
        layoutBar()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    /// 岛体收起态的底角有效半径（物理 pt）：与 IslandViewModel.collapsedCornerRadius 同一套规则，
    /// 以基准屏实际生效的 18.75pt 随 designScale 等比缩放，再受菜单栏物理高度的一半限制。
    /// 任务态和普通收起态共用这条曲线，底条遮罩才能和岛体圆下沿保持一致。
    private var effectiveCornerRadius: CGFloat {
        let halfBar = ScreenGeometry.barHeight(ScreenGeometry.targetScreen()) / 2
        return min(IslandMetrics.referenceCollapsedCorner * designScale, halfBar)
    }

    /// 让底条和岛的圆下沿共用同一段曲线：左右端点贴边，但被底部圆角裁掉，
    /// 不会在透明角落里露出来。
    private func updateMask() {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }
        let r = min(effectiveCornerRadius, w / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: r, y: 0))
        path.addLine(to: CGPoint(x: w - r, y: 0))
        path.addArc(center: CGPoint(x: w - r, y: r), radius: r,
                    startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        path.addLine(to: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: 0, y: h))
        path.addLine(to: CGPoint(x: 0, y: r))
        path.addArc(center: CGPoint(x: r, y: r), radius: r,
                    startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
        path.closeSubpath()
        maskLayer.frame = bounds
        maskLayer.path = path
    }

    private func layoutBar(animated: Bool = false, duration: CFTimeInterval = 0.32) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            CATransaction.setAnimationDuration(duration)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        }
        let width = bounds.width - inset * 2
        let y: CGFloat = 0
        // 空轨不画颜色：没有进度的部分就是黑色岛体，只显示已经走到的进度条。
        track.backgroundColor = NSColor.clear.cgColor
        track.shadowOpacity = 0
        // 只按真实 todo 比例画；没有可靠总数时留空轨，但在起点加一颗渐变光点表示运行中。
        let segmentWidth = progress.map { max(0, min(width, width * $0)) } ?? 0
        // 收尾动画走到 100% 时把进度条切成成功绿，随后再弹完成提示。
        let completed = (progress ?? 0) >= 0.999
        fill.backgroundColor = (completed ? successColor : normalColor).cgColor
        glow.backgroundColor = (completed ? successColor : NSColor.white.withAlphaComponent(0.96)).cgColor
        glow.shadowColor = (completed ? successColor : NSColor.white).cgColor
        let showLiveDot = running && segmentWidth < 1
        let glowSpan = showLiveDot ? min(18 * designScale, width) : segmentWidth
        let spillWidth = min(glowSpan, 28 * designScale)
        if showLiveDot {
            spill.colors = [
                NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 0).cgColor,
                NSColor(calibratedWhite: 1, alpha: 0.9).cgColor
            ]
        } else {
            spill.colors = [
                NSColor(calibratedWhite: 1, alpha: 0).cgColor,
                NSColor(calibratedWhite: 1, alpha: 0.9).cgColor
            ]
        }

        track.frame = CGRect(x: inset, y: y, width: width, height: barHeight)
        if showLiveDot {
            updateLiveDot(dotWidth: glowSpan, trackWidth: width, y: y, height: barHeight)
        } else {
            segment.removeAnimation(forKey: liveAnimationKey)
            segment.frame = CGRect(x: inset, y: y, width: glowSpan, height: barHeight)
            liveDotWidth = 0
            liveTrackWidth = 0
        }
        fill.frame = CGRect(x: 0, y: 0, width: segmentWidth, height: barHeight)
        fill.isHidden = showLiveDot
        fill.opacity = running ? 1 : 0.6
        spill.frame = CGRect(x: max(0, glowSpan - spillWidth), y: 0, width: spillWidth, height: barHeight)
        glow.frame = CGRect(x: max(0, glowSpan - barHeight), y: 0, width: barHeight, height: barHeight)
        CATransaction.commit()
    }

    /// 没有 todo 时让光点在整条轨道上来回走；有真实进度时交给 fill 的比例。
    private func updateLiveDot(dotWidth: CGFloat, trackWidth: CGFloat, y: CGFloat, height: CGFloat) {
        guard dotWidth > 0, trackWidth > 0 else { return }
        segment.position.y = y + height / 2
        let needsRestart = segment.animation(forKey: liveAnimationKey) == nil
            || abs(liveDotWidth - dotWidth) > 0.5
            || abs(liveTrackWidth - trackWidth) > 0.5
        guard needsRestart else { return }

        segment.removeAnimation(forKey: liveAnimationKey)
        liveDotWidth = dotWidth
        liveTrackWidth = trackWidth
        segment.bounds = CGRect(x: 0, y: 0, width: dotWidth, height: height)
        segment.position = CGPoint(x: inset + dotWidth / 2, y: y + height / 2)
        guard !LiquidGlassAccessibility.loopsSuppressed else { return }

        let animation = CAKeyframeAnimation(keyPath: "position.x")
        animation.values = [inset + dotWidth / 2, inset + trackWidth - dotWidth / 2]
        animation.keyTimes = [0, 1]
        animation.duration = 1.7
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.isRemovedOnCompletion = false
        segment.add(animation, forKey: liveAnimationKey)
    }
}
