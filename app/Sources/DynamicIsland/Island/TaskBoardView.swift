import AppKit
import SwiftUI

/// AI 任务面板的展开/分组状态。设置窗口之外只影响这个面板。
@MainActor
final class AIBoardState: ObservableObject {
    static let shared = AIBoardState()

    /// 整个 AI 面板是否收成一行摘要。
    @Published var boardCollapsed = false
    /// 按 AI 软件分别收起会话。
    @Published var collapsedSources: Set<String> = []

    func isCollapsed(_ source: HarnessTaskSource) -> Bool {
        collapsedSources.contains(source.boardKey)
    }

    func toggle(_ source: HarnessTaskSource) {
        if collapsedSources.contains(source.boardKey) {
            collapsedSources.remove(source.boardKey)
        } else {
            collapsedSources.insert(source.boardKey)
        }
    }
}

private extension HarnessTaskSource {
    var boardKey: String {
        switch self {
        case .dsh: return "dsh"
        case .chatgpt: return "chatgpt"
        }
    }

    var appName: String {
        switch self {
        case .dsh: return "DeepSeek Harness"
        case .chatgpt: return "ChatGPT"
        }
    }

    var appIcon: String {
        switch self {
        case .dsh: return "chart.bar.xaxis"
        case .chatgpt: return "bubble.left.and.bubble.right.fill"
        }
    }

    var emptyHint: String {
        switch self {
        case .dsh: return "在 DSH 里发一条消息，进度会显示在这里"
        case .chatgpt: return "在 ChatGPT 里发一条消息，进度会显示在这里"
        }
    }
}

/// AI 任务面板：按软件分组，组名右侧可收起，列表可上下滚动查看其他 AI。
struct TaskBoardView: View {
    @ObservedObject var harness: HarnessService = HarnessService.shared
    @ObservedObject var board: AIBoardState = AIBoardState.shared

    private let sources: [HarnessTaskSource] = [.dsh, .chatgpt]

    private var runningCount: Int {
        harness.tasks.filter { $0.running }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header

            if board.boardCollapsed {
                collapsedSummary
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(sources, id: \.boardKey) { source in
                            appGroup(source)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { HarnessService.shared.refresh() }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
            Text("AI 任务")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 6)
            Text(runningCount > 0 ? "\(runningCount) 个运行中" : "空闲")
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.32))
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    board.boardCollapsed.toggle()
                }
            } label: {
                Image(systemName: board.boardCollapsed ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(board.boardCollapsed ? "展开 AI 任务" : "收起 AI 任务")
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    if value.translation.height < -12 {
                        withAnimation(.easeInOut(duration: 0.18)) { board.boardCollapsed = false }
                    }
                }
        )
    }

    private var collapsedSummary: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Circle()
                    .fill(runningCount > 0
                        ? Color(red: 0.44, green: 0.68, blue: 0.97)
                        : Color.white.opacity(0.18))
                    .frame(width: 5, height: 5)
                if runningCount > 0 {
                    Text(harness.tasks.filter { $0.running }.prefix(2).map(\.title).joined(separator: " · "))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text("现在没有任务")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 6)
                Text("上划查看")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.26))
                Image(systemName: "chevron.up")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.3))
            }

            // 收起态保留每个 AI 软件一行状态，面板不会留一大块空白。
            ForEach(sources, id: \.boardKey) { source in
                let tasks = harness.tasks.filter { $0.source == source }
                HStack(spacing: 6) {
                    Image(systemName: source.appIcon)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                    Text(source.appName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                    Spacer(minLength: 6)
                    Text(tasks.contains(where: { $0.running })
                        ? "\(tasks.filter { $0.running }.count) 个运行中"
                        : (tasks.isEmpty ? "无任务" : "空闲"))
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.28))
                }
            }
        }
        .padding(.top, 1)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.18)) { board.boardCollapsed = false }
        }
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    if value.translation.height < -12 {
                        withAnimation(.easeInOut(duration: 0.18)) { board.boardCollapsed = false }
                    }
                }
        )
    }

    /// 正在跑的会话都要显示；空闲会话只保留最近两条，避免把整个历史列表塞进来。
    private func visibleTasks(for source: HarnessTaskSource) -> [HarnessTask] {
        let all = harness.tasks.filter { $0.source == source }
        let running = all.filter { $0.running }
        let idle = all.filter { !$0.running }.prefix(2)
        return running + idle
    }

    private func appGroup(_ source: HarnessTaskSource) -> some View {
        let tasks = visibleTasks(for: source)
        let collapsed = board.isCollapsed(source)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: source.appIcon)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                Text(source.appName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 6)
                Text(tasks.contains(where: { $0.running }) ? "运行中" : (tasks.isEmpty ? "无任务" : "空闲"))
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.28))
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        board.toggle(source)
                    }
                } label: {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))
                        .frame(width: 18, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(collapsed ? "展开\(source.appName)会话" : "收起\(source.appName)会话")
            }

            if !collapsed {
                if tasks.isEmpty {
                    Text(source.emptyHint)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.24))
                        .lineLimit(2)
                        .padding(.leading, 2)
                        .padding(.bottom, 1)
                } else {
                    ForEach(tasks) { task in
                        row(task)
                    }
                }
            }
        }
    }

    private func row(_ task: HarnessTask) -> some View {
        Button {
            HarnessLink.open(task: task)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(task.running
                            ? Color(red: 0.44, green: 0.68, blue: 0.97)
                            : Color.white.opacity(0.18))
                        .frame(width: 5, height: 5)
                    Text(task.sessionTitle)
                        .font(.system(size: 12, weight: .medium))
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
        }
        .buttonStyle(.plain)
        .help("打开 \(task.source.appName)")
    }
}

private extension HarnessTask {
    /// ChatGPT 的标题带了软件名前缀，面板里已经分组，行内只留线程名。
    var sessionTitle: String {
        if source == .chatgpt, title.hasPrefix("ChatGPT · ") {
            return String(title.dropFirst("ChatGPT · ".count))
        }
        return title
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
        track.backgroundColor = NSColor.clear.cgColor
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
        // 空轨不画颜色：没有进度的部分就是黑色岛体，只显示已经走到的进度条。
        track.backgroundColor = NSColor.clear.cgColor
        track.shadowOpacity = 0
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
