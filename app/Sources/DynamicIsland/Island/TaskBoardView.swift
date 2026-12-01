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
        .contentShape(Rectangle())
        .onTapGesture {
            if task.running {
                HarnessLink.openSession(title: task.title, lastActive: task.lastActive)
            }
        }
    }
}

/// 进度条：有 todo 时是确定进度；运行中但还没有 todo 时，整段沿轨道来回滑动表示「还在跑」。
/// 全部走 CALayer 动画，不产生 SwiftUI 每帧重算。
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
    /// 末端亮点：方块，和进度条等高，右缘贴着末端，不做动画。
    private let glow = CALayer()
    /// 末端白色渐变光：从条形颜色过渡到白光，越靠近末端越亮。
    private let spill = CAGradientLayer()
    /// 装 fill / spill / glow 的容器；没有 todo 时整段沿轨道来回滑动。
    private let segment = CALayer()
    private var marqueeWidth: CGFloat = 0
    private var progress: Double?
    private var running = false
    private let barHeight: CGFloat = 3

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
        spill.cornerRadius = 1.5
        spill.masksToBounds = true
        spill.isHidden = true

        glow.bounds = CGRect(x: 0, y: 0, width: barHeight, height: barHeight)
        glow.cornerRadius = 0
        glow.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.96).cgColor
        glow.shadowOpacity = 0
        glow.isHidden = true
        layer?.addSublayer(track)
        layer?.addSublayer(segment)
        segment.addSublayer(fill)
        segment.addSublayer(spill)
        segment.addSublayer(glow)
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
        let segmentWidth: CGFloat
        if let progress {
            segmentWidth = max(1.5, width * progress)
        } else if running {
            segmentWidth = max(12, width * 0.32)
        } else {
            segmentWidth = 0
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = CGRect(x: 0, y: y, width: width, height: height)
        segment.frame = CGRect(x: 0, y: y, width: segmentWidth, height: height)
        fill.frame = CGRect(x: 0, y: 0, width: segmentWidth, height: height)
        let spillWidth = min(segmentWidth, 28)
        spill.frame = CGRect(x: max(0, segmentWidth - spillWidth), y: 0, width: spillWidth, height: height)

        // 末端亮点与白光渐变跟着整段走，没有 todo 时也一起滑动。
        let showEnd = running && segmentWidth > 0
        glow.isHidden = !showEnd
        spill.isHidden = !showEnd
        glow.position = CGPoint(x: max(0, segmentWidth - barHeight / 2), y: height / 2)
        fill.opacity = 1
        CATransaction.commit()

        // 有 todo 时停在实际比例；没有 todo 时整段来回扫，不再固定在 32% 不动。
        let shouldMarquee = progress == nil && running && segmentWidth > 0 && segmentWidth < width
        if shouldMarquee {
            if segment.animation(forKey: "marquee") == nil || marqueeWidth != width {
                segment.removeAnimation(forKey: "marquee")
                let anim = CABasicAnimation(keyPath: "position.x")
                anim.fromValue = segmentWidth / 2
                anim.toValue = width - segmentWidth / 2
                anim.duration = 2.2
                anim.autoreverses = true
                anim.repeatCount = .infinity
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                segment.add(anim, forKey: "marquee")
            }
            marqueeWidth = width
        } else {
            segment.removeAnimation(forKey: "marquee")
            marqueeWidth = 0
            segment.position = CGPoint(x: segmentWidth / 2, y: y + height / 2)
        }
    }
}
