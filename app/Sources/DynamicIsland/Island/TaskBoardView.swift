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

    func isCollapsed(_ id: String) -> Bool {
        collapsedSources.contains(id)
    }

    func toggle(_ id: String) {
        if collapsedSources.contains(id) {
            collapsedSources.remove(id)
        } else {
            collapsedSources.insert(id)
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
}

/// 面板里的一个 AI 软件。任务源之外的客户端只显示入口和「暂无会话」。
struct AIBoardApp: Identifiable {
    let id: String
    let name: String
    let icon: String
    let bundleID: String?
    let url: URL?
    let source: HarnessTaskSource?
}

/// 按本机实际安装情况发现 AI 客户端：内置 DSH / ChatGPT，再扫 /Applications 里的常见 AI 软件。
enum AIAppCatalog {
    private struct Known {
        let name: String
        let bundleID: String
        let icon: String
        let source: HarnessTaskSource?
        let keywords: [String]
    }

    private static let known: [Known] = [
        Known(name: "DeepSeek Harness", bundleID: "com.deepseek.dsh", icon: "chart.bar.xaxis",
              source: .dsh, keywords: ["deepseek harness"]),
        Known(name: "ChatGPT", bundleID: "com.openai.codex", icon: "bubble.left.and.bubble.right.fill",
              source: .chatgpt, keywords: ["chatgpt"]),
        Known(name: "Claude", bundleID: "com.anthropic.claudefordesktop", icon: "sparkles",
              source: nil, keywords: ["claude"]),
        Known(name: "Perplexity", bundleID: "ai.perplexity.perplexity", icon: "magnifyingglass",
              source: nil, keywords: ["perplexity"]),
        Known(name: "Gemini", bundleID: "com.google.gemini", icon: "diamond.fill",
              source: nil, keywords: ["gemini"]),
        Known(name: "Copilot", bundleID: "com.microsoft.copilot", icon: "paperplane.fill",
              source: nil, keywords: ["copilot"]),
        Known(name: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92", icon: "cursorarrow.rays",
              source: nil, keywords: ["cursor"])
    ]

    static func installed() -> [AIBoardApp] {
        var result: [AIBoardApp] = []
        var seenNames = Set<String>()
        var seenBundles = Set<String>()

        // DSH 不一定在 /Applications，但只要有 ~/.dsh 就说明这台机器在用。
        if FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.dsh") {
            result.append(AIBoardApp(
                id: "dsh",
                name: "DeepSeek Harness",
                icon: "chart.bar.xaxis",
                bundleID: "com.deepseek.dsh",
                url: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.deepseek.dsh"),
                source: .dsh
            ))
            seenNames.insert("deepseek harness")
            seenBundles.insert("com.deepseek.dsh")
        }

        for item in known {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID) else { continue }
            if seenBundles.contains(item.bundleID) { continue }
            result.append(AIBoardApp(
                id: item.bundleID,
                name: item.name,
                icon: item.icon,
                bundleID: item.bundleID,
                url: url,
                source: item.source
            ))
            seenBundles.insert(item.bundleID)
            seenNames.insert(item.name.lowercased())
        }

        // 已知 bundle id 之外的客户端：扫 /Applications，只收名字里明确带 AI 品牌的应用。
        let keywords = ["chatgpt", "claude", "perplexity", "gemini", "copilot", "cursor", "deepseek"]
        let applications = (try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? []
        for file in applications where file.hasSuffix(".app") {
            let name = String(file.dropLast(4))
            let lower = name.lowercased()
            guard keywords.contains(where: { lower.contains($0) }) else { continue }
            guard !seenNames.contains(lower) else { continue }
            let url = URL(fileURLWithPath: "/Applications/" + file)
            let bundleID = Bundle(url: url)?.bundleIdentifier
            if let bundleID, seenBundles.contains(bundleID) { continue }
            let icon: String
            if lower.contains("chatgpt") { icon = "bubble.left.and.bubble.right.fill" }
            else if lower.contains("claude") { icon = "sparkles" }
            else if lower.contains("perplexity") || lower.contains("gemini") { icon = "magnifyingglass" }
            else if lower.contains("cursor") { icon = "cursorarrow.rays" }
            else { icon = "sparkles" }
            result.append(AIBoardApp(
                id: bundleID ?? name,
                name: name,
                icon: icon,
                bundleID: bundleID,
                url: url,
                source: nil
            ))
            seenNames.insert(lower)
            if let bundleID { seenBundles.insert(bundleID) }
        }

        return result
    }
}

/// AI 任务面板：按实际安装的软件分组，组名右侧可收起，列表可上下滚动。
struct TaskBoardView: View {
    @ObservedObject var harness: HarnessService = HarnessService.shared
    @ObservedObject var board: AIBoardState = AIBoardState.shared

    private var apps: [AIBoardApp] {
        AIAppCatalog.installed()
    }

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
                        ForEach(apps) { app in
                            appGroup(app)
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

    /// 第一行只留运行数和收起箭头，不再写「AI 任务」，也不带 sparkles。
    private var header: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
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

    /// 正在跑的会话都要显示；空闲会话只保留最近两条。
    private func visibleTasks(for source: HarnessTaskSource?) -> [HarnessTask] {
        guard let source else { return [] }
        let all = harness.tasks.filter { $0.source == source }
        let running = all.filter { $0.running }
        let idle = all.filter { !$0.running }.prefix(1)
        return running + idle
    }

    private func appGroup(_ app: AIBoardApp) -> some View {
        let tasks = visibleTasks(for: app.source)
        let collapsed = board.isCollapsed(app.id)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                // 只有软件名/图标这一小块跳转；整行其余区域是展开/收起。
                Button {
                    open(app)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: app.icon)
                            .font(.system(size: 9.5, weight: .medium))
                        Text(app.name)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(0.7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开 \(app.name)")

                Spacer(minLength: 6)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        board.toggle(app.id)
                    }
                } label: {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))
                        .frame(width: 18, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(collapsed ? "展开\(app.name)会话" : "收起\(app.name)会话")
            }
            .padding(.vertical, 1)
            .contentShape(Rectangle())
            .background(
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            board.toggle(app.id)
                        }
                    }
            )

            if !collapsed {
                if tasks.isEmpty {
                    Text("暂无会话")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.22))
                        .padding(.leading, 16)
                } else {
                    ForEach(tasks) { task in
                        row(task)
                    }
                }
            }
        }
    }

    private func open(_ app: AIBoardApp) {
        switch app.source {
        case .dsh:
            HarnessLink.focus()
        case .chatgpt:
            HarnessLink.focusChatGPT()
        case nil:
            if let url = app.url {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            } else if let bundleID = app.bundleID,
                      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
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