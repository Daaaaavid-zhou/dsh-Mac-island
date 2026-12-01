import AppKit
import QuartzCore

/// 收起态最下方的细进度条：蓝条 + 末端白色渐变光 + 小方块。
/// 直接用 AppKit 子视图叠在 SwiftUI 宿主之上，避免底部区域的渲染问题。
final class CollapsedTaskBarView: NSView {
    private let track = CALayer()
    private let fill = CALayer()
    private let spill = CAGradientLayer()
    private let glow = CALayer()
    /// 装 fill / spill / glow 的容器；没有 todo 时整段沿轨道来回滑动。
    private let segment = CALayer()
    private var marqueeWidth: CGFloat = 0
    private let inset: CGFloat = 0
    private let barHeight: CGFloat = 3
    private let maskLayer = CAShapeLayer()
    var onClick: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        maskLayer.fillColor = NSColor.black.cgColor
        layer?.mask = maskLayer

        track.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        track.cornerRadius = 1.5
        fill.backgroundColor = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1).cgColor
        fill.cornerRadius = 1.5
        spill.colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.9).cgColor]
        spill.startPoint = CGPoint(x: 0, y: 0.5)
        spill.endPoint = CGPoint(x: 1, y: 0.5)
        // 渐变本身是矩形，裁成小胶囊，避免条尾露出直角。
        spill.cornerRadius = 1.5
        spill.masksToBounds = true
        glow.backgroundColor = NSColor.white.withAlphaComponent(0.96).cgColor
        glow.shadowColor = NSColor.white.cgColor
        glow.shadowOpacity = 0.6
        glow.shadowRadius = 3
        glow.shadowOffset = .zero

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

    func update(progress: Double?, running: Bool, animated: Bool = false) {
        self.progress = progress
        self.running = running
        needsLayout = true
        layoutBar(animated: animated)
    }

    private var progress: Double?
    private var running = false

    override func layout() {
        super.layout()
        updateMask()
        layoutBar()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    /// 让底条和岛的圆下沿共用同一段曲线：左右端点贴边，但被底部圆角裁掉，
    /// 不会在透明角落里露出来。
    private func updateMask() {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }
        let r = min(IslandMetrics.collapsedCorner, w / 2)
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

    private func layoutBar(animated: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            CATransaction.setAnimationDuration(0.32)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        }
        let width = bounds.width - inset * 2
        let y: CGFloat = 0
        let segmentWidth: CGFloat
        if let progress {
            segmentWidth = max(barHeight, min(width, width * progress))
        } else if running {
            segmentWidth = max(12, width * 0.32)
        } else {
            segmentWidth = 0
        }
        let spillWidth = min(segmentWidth, 28)

        track.frame = CGRect(x: inset, y: y, width: width, height: barHeight)
        segment.frame = CGRect(x: inset, y: y, width: segmentWidth, height: barHeight)
        fill.frame = CGRect(x: 0, y: 0, width: segmentWidth, height: barHeight)
        fill.opacity = running ? 1 : 0.6
        spill.frame = CGRect(x: max(0, segmentWidth - spillWidth), y: 0, width: spillWidth, height: barHeight)
        glow.frame = CGRect(x: max(0, segmentWidth - barHeight), y: 0, width: barHeight, height: barHeight)
        CATransaction.commit()

        // 没有 todo 时不再固定在一段 32% 的条上，整段带着末端亮点沿轨道来回扫。
        let shouldMarquee = progress == nil && running && segmentWidth > 0 && segmentWidth < width
        if shouldMarquee {
            if segment.animation(forKey: "marquee") == nil || marqueeWidth != width {
                segment.removeAnimation(forKey: "marquee")
                let anim = CABasicAnimation(keyPath: "position.x")
                anim.fromValue = inset + segmentWidth / 2
                anim.toValue = inset + width - segmentWidth / 2
                anim.duration = 2.4
                anim.autoreverses = true
                anim.repeatCount = .infinity
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                segment.add(anim, forKey: "marquee")
            }
            marqueeWidth = width
        } else {
            segment.removeAnimation(forKey: "marquee")
            marqueeWidth = 0
            segment.position = CGPoint(x: inset + segmentWidth / 2, y: y + barHeight / 2)
        }
    }
}
