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
                    .frame(height: 3)
            }
        }
    }
}

/// 进度条：有 todo 时是确定进度；运行中但还没有 todo 时用小段亮度呼吸表示「还在跑」。
/// 用 CALayer 动画，不产生 SwiftUI 每帧重算。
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
    private var progress: Double?
    private var running = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        track.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        track.cornerRadius = 1.5
        fill.backgroundColor = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1).cgColor
        fill.cornerRadius = 1.5
        layer?.addSublayer(track)
        layer?.addSublayer(fill)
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
        let height: CGFloat = 3

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = CGRect(x: 0, y: 0, width: width, height: height)

        if let progress {
            fill.removeAnimation(forKey: "pulse")
            fill.opacity = 1
            fill.frame = CGRect(x: 0, y: 0, width: max(1.5, width * progress), height: height)
        } else if running {
            fill.frame = CGRect(x: 0, y: 0, width: max(12, width * 0.32), height: height)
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
            fill.frame = CGRect(x: 0, y: 0, width: 0, height: height)
        }
        CATransaction.commit()
    }
}
