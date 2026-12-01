import AppKit
import QuartzCore

/// 收起态最下方的细进度条：蓝条 + 末端白色渐变光 + 小方块。
/// 直接用 AppKit 子视图叠在 SwiftUI 宿主之上，避免底部区域的渲染问题。
final class CollapsedTaskBarView: NSView {
    private let track = CALayer()
    private let fill = CALayer()
    private let spill = CAGradientLayer()
    private let glow = CALayer()
    private let inset: CGFloat = 18
    private let barHeight: CGFloat = 3

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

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
        layer?.addSublayer(fill)
        layer?.addSublayer(spill)
        layer?.addSublayer(glow)
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(progress: Double?, running: Bool) {
        self.progress = progress
        self.running = running
        needsLayout = true
        layoutBar()
    }

    private var progress: Double?
    private var running = false

    override func layout() {
        super.layout()
        layoutBar()
    }

    private func layoutBar() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let width = bounds.width - inset * 2
        let y = (bounds.height - barHeight) / 2
        let fraction = progress ?? 0.32
        let end = max(barHeight, min(width, width * fraction))
        let spillWidth = min(end, 28)

        track.frame = CGRect(x: inset, y: y, width: width, height: barHeight)
        fill.frame = CGRect(x: inset, y: y, width: end, height: barHeight)
        fill.opacity = running ? 1 : 0.6
        spill.frame = CGRect(x: inset + end - spillWidth, y: y, width: spillWidth, height: barHeight)
        glow.frame = CGRect(x: inset + end - barHeight, y: y, width: barHeight, height: barHeight)
        CATransaction.commit()
    }
}
