import AppKit
import QuartzCore
import SwiftUI

/// 收起 / 展开态的四根音波。
///
/// 用 CALayer + CABasicAnimation 来跑：动画交给窗口服务器，CPU 只在一开始付一次钱。
/// 之前的 TimelineView(.animation) 每帧都要重算 SwiftUI body 和一次 CA 提交，30fps 会稳定吃掉几个点 CPU。
struct WaveBarsView: NSViewRepresentable {
    var color: NSColor
    var playing: Bool
    @ObservedObject private var power = PowerService.shared

    private var suppressesLoops: Bool {
        LiquidGlassAccessibility.reduceMotion || power.isLowPowerMode
    }

    func makeNSView(context: Context) -> WaveBarsNSView {
        let view = WaveBarsNSView()
        view.color = color
        view.playing = playing
        view.reducesMotion = suppressesLoops
        return view
    }

    func updateNSView(_ view: WaveBarsNSView, context: Context) {
        view.reducesMotion = suppressesLoops
        view.color = color
        view.playing = playing
    }
}

final class WaveBarsNSView: NSView {
    private let barCount = 4
    private let barWidth: CGFloat = 2.6
    private let spacing: CGFloat = 2.5
    private let maxHeight: CGFloat = 16
    private var bars: [CALayer] = []

    var color: NSColor = .white {
        didSet { applyColor() }
    }

    var playing = false {
        didSet { if playing != oldValue { applyPlaying() } }
    }
    var reducesMotion = false {
        didSet { if reducesMotion != oldValue { applyPlaying() } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        for _ in 0..<barCount {
            let bar = CALayer()
            bar.cornerRadius = barWidth / 2
            layer?.addSublayer(bar)
            bars.append(bar)
        }
        applyColor()
        applyPlaying()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing
        var x = (bounds.width - totalWidth) / 2
        for bar in bars {
            bar.bounds = CGRect(x: 0, y: 0, width: barWidth, height: maxHeight)
            bar.position = CGPoint(x: x + barWidth / 2, y: bounds.height / 2)
            x += barWidth + spacing
        }
    }

    private func applyColor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in bars { bar.backgroundColor = color.cgColor }
        CATransaction.commit()
    }

    private func applyPlaying() {
        if playing && !reducesMotion {
            for (index, bar) in bars.enumerated() {
                bar.removeAnimation(forKey: "pulse")
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                bar.transform = CATransform3DIdentity
                CATransaction.commit()

                let pulse = CABasicAnimation(keyPath: "transform.scale.y")
                pulse.fromValue = 0.3
                pulse.toValue = 1.0
                pulse.duration = 0.5 + Double(index) * 0.09
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                pulse.timeOffset = Double(index) * 0.13
                pulse.isRemovedOnCompletion = false
                bar.add(pulse, forKey: "pulse")
            }
        } else if playing {
            // 减弱动态效果：仍用高低不同的静态柱表示“正在播放”，但不循环动画。
            let levels: [CGFloat] = [0.58, 1.0, 0.72, 0.48]
            for (index, bar) in bars.enumerated() {
                bar.removeAnimation(forKey: "pulse")
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                bar.transform = CATransform3DMakeScale(1, levels[index], 1)
                CATransaction.commit()
            }
        } else {
            for bar in bars {
                bar.removeAnimation(forKey: "pulse")
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                bar.transform = CATransform3DMakeScale(1, 0.3, 1)
                CATransaction.commit()
            }
        }
    }
}
