import AppKit
import SwiftUI

/// 导航最右侧的「DSH 任务」：列出正在跑的会话与进度。
struct TaskBoardView: View {
    @ObservedObject var harness: HarnessService = HarnessService.shared

    private var rows: [HarnessTask] { Array(harness.tasks.prefix(3)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Text("DeepSeek Harness")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(harness.tasks.contains(where: { $0.running }) ? "运行中" : "空闲")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.32))
            }

            if rows.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("现在没有任务")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.45))
                    Text("在 DSH 里发一条消息，进度会显示在这里")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.26))
                }
                .padding(.top, 2)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(rows) { task in
                        row(task)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { HarnessService.shared.refresh() }
    }

    private func row(_ task: HarnessTask) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Circle()
                    .fill(task.running ? Color(red: 0.44, green: 0.68, blue: 0.97) : Color.white.opacity(0.18))
                    .frame(width: 5, height: 5)
                Text(task.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(task.running ? 0.92 : 0.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Text(task.detail)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.36))
            }
            if task.running {
                TaskProgressBar(progress: task.progress, running: true)
                    .frame(height: 8)
            }
        }
    }
}

/// 进度条：有 todo 时是确定进度；运行中但还没有 todo 时用小段亮度呼吸表示「还在跑」。
/// 运行中时末端有一颗会呼吸的发光点。全部走 CALayer 动画，不产生 SwiftUI 每帧重算。
struct TaskProgressBar: NSViewRepresentable {
    var progress: Double?
    var running: Bool

    func makeNSView(context: Context) -> TaskBarLayerView {
        TaskBarLayerView()
    }

    func updateNSView(_ view: TaskBarLayerView, context: Context) {
        view.apply(progress: progress, running: running)
    }
}

final class TaskBarLayerView: NSView {
    private let track = CALayer()
    private let fill = CALayer()
    /// 末端亮点：方块，只在运行中显示，亮度/大小呼吸。
    private let glow = CALayer()
    /// 末端白色渐变光：从条形颜色过渡到白光，越靠近末端越亮。
    private let spill = CAGradientLayer()
    private var progress: Double?
    private var running = false
    private let barHeight: CGFloat = 3
    private let glowSize: CGFloat = 5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        track.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        track.cornerRadius = 1.5
        fill.backgroundColor = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1).cgColor
        fill.cornerRadius = 1.5
        spill.colors = [
            NSColor(calibratedWhite: 1, alpha: 0).cgColor,
            NSColor(calibratedWhite: 1, alpha: 0.9).cgColor
        ]
        spill.startPoint = CGPoint(x: 0, y: 0.5)
        spill.endPoint = CGPoint(x: 1, y: 0.5)
        spill.isHidden = true

        glow.bounds = CGRect(x: 0, y: 0, width: 5, height: 5)
        glow.cornerRadius = 0
        glow.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.96).cgColor
        glow.shadowColor = NSColor(calibratedWhite: 1, alpha: 1).cgColor
        glow.shadowOffset = .zero
        glow.shadowRadius = 3.5
        glow.shadowOpacity = 0.9
        glow.isHidden = true
        layer?.addSublayer(track)
        layer?.addSublayer(fill)
        layer?.addSublayer(spill)
        layer?.addSublayer(glow)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func apply(progress: Double?, running: Bool) {
        self.progress = progress
        self.running = running
        needsLayout = true
        layoutLayers()
    }

    override func layout() {
        super.layout()
        layoutLayers()
    }

    private func layoutLayers() {
        let width = bounds.width
        guard width > 0 else { return }
        let height = barHeight
        let y = (bounds.height - height) / 2
        let end: CGFloat
        if let progress {
            end = max(1.5, width * progress)
        } else if running {
            end = max(12, width * 0.32)
        } else {
            end = 0
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = CGRect(x: 0, y: y, width: width, height: height)

        if let progress {
            fill.removeAnimation(forKey: "pulse")
            fill.opacity = 1
            fill.frame = CGRect(x: 0, y: y, width: end, height: height)
        } else if running {
            fill.frame = CGRect(x: 0, y: y, width: end, height: height)
            fill.opacity = 1
            if fill.animation(forKey: "pulse") == nil {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 0.22
                pulse.toValue = 0.85
                pulse.duration = 0.95
                pulse.autoreverses = true
                pulse.repeatCount = .infinity
                fill.add(pulse, forKey: "pulse")
            }
        } else {
            fill.removeAnimation(forKey: "pulse")
            fill.opacity = 1
            fill.frame = CGRect(x: 0, y: y, width: 0, height: height)
        }

        // 末端亮点与白光渐变：运行中才显示，位置跟着进度条末端走
        let showEnd = running && end > 0
        glow.isHidden = !showEnd
        spill.isHidden = !showEnd
        glow.position = CGPoint(x: end, y: bounds.height / 2)
        let spillWidth = min(end, 28)
        spill.frame = CGRect(x: end - spillWidth, y: y, width: spillWidth, height: height)
        CATransaction.commit()
        startGlowIfNeeded()
    }

    private func startGlowIfNeeded() {
        guard glow.animation(forKey: "glowScale") == nil else { return }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.82
        scale.toValue = 1.18
        scale.duration = 0.85
        scale.autoreverses = true
        scale.repeatCount = .infinity
        scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let alpha = CABasicAnimation(keyPath: "opacity")
        alpha.fromValue = 0.55
        alpha.toValue = 1.0
        alpha.duration = 0.85
        alpha.autoreverses = true
        alpha.repeatCount = .infinity
        alpha.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(scale, forKey: "glowScale")
        glow.add(alpha, forKey: "glowAlpha")

        let spillAlpha = CABasicAnimation(keyPath: "opacity")
        spillAlpha.fromValue = 0.72
        spillAlpha.toValue = 1.0
        spillAlpha.duration = 0.85
        spillAlpha.autoreverses = true
        spillAlpha.repeatCount = .infinity
        spillAlpha.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        spill.add(spillAlpha, forKey: "spillAlpha")
    }
}
