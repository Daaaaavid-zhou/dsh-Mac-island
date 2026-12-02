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

/// 进度条：只按真实 todo 完成比例画；没有 todo 或总数未知时留空轨，不做假动画。
/// 全部走 CALayer，不产生 SwiftUI 每帧重算。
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
    /// 装 fill / spill / glow 的容器。
    private let segment = CALayer()
    private var progress: Double?
    private var running = false
    private let barHeight: CGFloat = 4
    private var liveDotWidth: CGFloat = 0
    private var liveTrackWidth: CGFloat = 0
    private let liveAnimationKey = "liveDot"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        track.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        track.cornerRadius = 2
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
        // 没有 todo 时留空轨，但用一条低饱和蓝线表示任务仍在运行，不伪造百分比。
        if running, progress == nil {
            track.backgroundColor = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 0.34).cgColor
            track.shadowColor = NSColor(calibratedRed: 0.44, green: 0.68, blue: 0.97, alpha: 1).cgColor
            track.shadowOpacity = 0.35
            track.shadowRadius = 2
        } else {
            track.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
            track.shadowOpacity = 0
        }
        // 只按真实 todo 比例画；没有可靠总数时留空轨，但在起点加一颗渐变光点表示运行中。
        let segmentWidth = progress.map { max(0, min(width, width * $0)) } ?? 0
        let showLiveDot = running && segmentWidth < 1
        let glowSpan = showLiveDot ? min(18, width) : segmentWidth

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = CGRect(x: 0, y: y, width: width, height: height)
        if showLiveDot {
            updateLiveDot(dotWidth: glowSpan, trackWidth: width, y: y, height: height)
        } else {
            segment.removeAnimation(forKey: liveAnimationKey)
            segment.frame = CGRect(x: 0, y: y, width: glowSpan, height: height)
            liveDotWidth = 0
            liveTrackWidth = 0
        }
        fill.frame = CGRect(x: 0, y: 0, width: segmentWidth, height: height)
        fill.isHidden = showLiveDot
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
        let spillWidth = min(glowSpan, 28)
        spill.frame = CGRect(x: max(0, segmentWidth - spillWidth), y: 0, width: spillWidth, height: height)

        let showEnd = running && glowSpan > 0
        glow.isHidden = !showEnd
        spill.isHidden = !showEnd
        glow.position = CGPoint(x: max(0, glowSpan - barHeight / 2), y: height / 2)
        fill.opacity = 1
        CATransaction.commit()
    }

    /// 没有 todo 时不能伪造百分比，但可以让这颗光点在整条轨道上来回走，
    /// 明确表示任务还在推进。只在尺寸变化时重建动画，避免每次刷新都跳回起点。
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
        segment.position = CGPoint(x: dotWidth / 2, y: y + height / 2)

        let animation = CAKeyframeAnimation(keyPath: "position.x")
        animation.values = [dotWidth / 2, trackWidth - dotWidth / 2]
        animation.keyTimes = [0, 1]
        animation.duration = 1.7
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.isRemovedOnCompletion = false
        segment.add(animation, forKey: liveAnimationKey)
    }
}
