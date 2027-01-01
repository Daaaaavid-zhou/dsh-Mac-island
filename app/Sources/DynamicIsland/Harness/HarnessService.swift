import AppKit
import Foundation

/// 一条 DSH 任务（一个会话）的进度快照。
enum HarnessTaskSource: Equatable {
    case dsh
    case chatgpt

    var taskSourceID: String {
        switch self {
        case .dsh: return "dsh"
        case .chatgpt: return "com.openai.codex"
        }
    }
}

struct HarnessTask: Identifiable, Equatable {
    let id: String
    let source: HarnessTaskSource
    let title: String
    let running: Bool
    let completed: Int
    let inProgress: Int
    let total: Int
    let step: Int
    let lastActive: Date
    /// 当前 turn 的开始时间；没有 todo 时用它做缓慢的进度估算。
    let turnStartedAt: Date?

    /// 有真实 todo 时按完成比例；没有 todo 时按当前 turn 已运行时间
    /// 平滑推进，封顶 90%，不会伪造 100%。
    var progress: Double? {
        if total > 0 {
            let weighted = Double(completed) + Double(inProgress) * 0.5
            return min(1, weighted / Double(total))
        }
        guard running, let start = turnStartedAt else { return nil }
        let elapsed = max(0, Date().timeIntervalSince(start))
        // 10 分钟大约走到 57%，30 分钟约 82%，之后慢慢逼近 90%。
        let estimate = 0.9 * (1 - exp(-elapsed / 600))
        return min(0.9, max(0.02, estimate))
    }

    var detail: String {
        if source == .chatgpt {
            return running ? "正在生成" : "空闲"
        }
        if running {
            if total > 0, step > 0 { return "第 \(step) 步 · \(completed)/\(total)" }
            if total > 0 { return "\(completed)/\(total)" }
            return step > 0 ? "第 \(step) 步" : "运行中"
        }
        return "空闲"
    }
}

/// 从 DSH 的会话缓存里读「现在有哪些任务、各自走到哪」。
///
/// Web GUI 的 /api 需要启动 URL 里的 token，桌面端拿不到，所以直接读
/// ~/.dsh/storages/session_projcache/sessions/session-*.json（未压缩的会话快照）。
/// 解析全部放在后台队列，只重新解析 mtime 变化的文件。
@MainActor
final class HarnessService: ObservableObject {
    static let shared = HarnessService()

    @Published private(set) var tasks: [HarnessTask] = []

    /// 运行中的任务已经按最近活跃排好序，第一条就是当前主任务。
    var primaryRunning: HarnessTask? { tasks.first { $0.running } }

    /// 某个任务从「运行中」变成「空闲」时回调（每条任务 30 秒内最多报一次）。
    var onTaskFinished: ((HarnessTask) -> Void)?

    private var timer: Timer?
    private var started = false
    private var scanning = false
    private var lastScanStartedAt: Date?
    private var mtimes: [String: Date] = [:]
    private var cached: [String: HarnessTask] = [:]
    /// 每个任务这一轮是什么时候开始跑的，用来过滤掉「刚闪一下就算完成」的抖动。
    private var runningSince: [String: Date] = [:]
    private var lastFinishedNotice: [String: Date] = [:]
    private let queue = DispatchQueue(label: "local.dsh.island.harness", qos: .utility)

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        refresh()
        let t = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { HarnessService.shared.refresh() }
        }
        t.tolerance = 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        started = false
    }

    func refresh() {
        guard !scanning else { return }
        // 低电量只把后台文件扫描从 1 秒放宽到约 2 秒，进度条与完成判断照常工作。
        if PowerService.shared.isLowPowerMode, let lastScanStartedAt,
           Date().timeIntervalSince(lastScanStartedAt) < 1.8 { return }
        scanning = true
        lastScanStartedAt = Date()
        let directory = HarnessScanner.directory
        let knownMtimes = mtimes
        let knownTasks = cached
        // NSRunningApplication 只在主线程取，后台扫描只读日志。
        let chatGPTApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").first
        let appInfo = ChatGPTAppInfo(running: chatGPTApp != nil, launchDate: chatGPTApp?.launchDate)
        queue.async { [weak self] in
            let result = HarnessScanner.scan(directory: directory, mtimes: knownMtimes, cached: knownTasks, chatGPTApp: appInfo)
            Task { @MainActor in
                guard let self else { return }
                self.apply(result)
            }
        }
    }

    private func apply(_ result: HarnessScanner.Result) {
        mtimes = result.mtimes
        cached = result.tasks
        tasks = result.ordered
        scanning = false

        // 用「上一轮在跑、这一轮不跑了」判断任务完成。要求至少跑过 20 秒，
        // 免得缓存文件写入过程中的瞬时抖动被当成一次完成提示。
        let now = Date()
        var running: Set<String> = []
        var byID: [String: HarnessTask] = [:]
        for task in result.ordered {
            byID[task.id] = task
            if task.running {
                running.insert(task.id)
                if runningSince[task.id] == nil { runningSince[task.id] = now }
            }
        }

        // 必须先拷贝成数组：直接在 dict.keys 上遍历的同时 removeValue 会踩到「遍历中修改集合」
        for id in Array(runningSince.keys) where !running.contains(id) {
            guard let since = runningSince.removeValue(forKey: id) else { continue }
            guard let task = byID[id] else { continue }
            let minimum: TimeInterval = task.source == .chatgpt ? 1 : 20
            guard now.timeIntervalSince(since) >= minimum else { continue }
            let noticeCooldown: TimeInterval = task.source == .chatgpt ? 1 : 30
            guard now.timeIntervalSince(lastFinishedNotice[id] ?? .distantPast) >= noticeCooldown else { continue }
            lastFinishedNotice[id] = now
            DebugLog.line("task finished: \(task.title)")
            onTaskFinished?(task)
        }
    }
}

/// 后台解析：只碰文件系统与 JSONSerialization。
private enum HarnessScanner {
    static var directory: URL {
        #if DEBUG
        // 调试用：用临时目录模拟任务，不碰真实会话缓存。
        if let override = ProcessInfo.processInfo.environment["ISLAND_HARNESS_DIR"],
           !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".dsh/storages/session_projcache/sessions", isDirectory: true)
    }

    struct Result {
        let mtimes: [String: Date]
        let tasks: [String: HarnessTask]
        let ordered: [HarnessTask]
    }

    static func scan(directory: URL, mtimes: [String: Date], cached: [String: HarnessTask], chatGPTApp: ChatGPTAppInfo) -> Result {
        var newMtimes: [String: Date] = [:]
        var newTasks: [String: HarnessTask] = [:]
        var all: [HarnessTask] = []
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )) ?? []

        for url in urls where url.pathExtension == "json" {
            let path = url.path
            let mtime = (try? url.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
            newMtimes[path] = mtime
            if mtimes[path] == mtime, let known = cached[path] {
                newTasks[path] = known
                all.append(known)
                continue
            }
            if let parsed = parse(url) {
                newTasks[path] = parsed
                all.append(parsed)
            }
        }

        // ChatGPT 桌面端（Codex）不在 DSH 的会话缓存里，单独读 app-server 日志。
        // 完成后的下一轮把 idle 快照留在列表里一次，让 HarnessService 能发出完成回调。
        let chatGPTKey = "__chatgpt__"
        let previousChatGPT = cached[chatGPTKey]
        switch ChatGPTScanner.probe(appInfo: chatGPTApp) {
        case .running(let activity):
            let task = HarnessTask(
                id: chatGPTKey,
                source: .chatgpt,
                title: activity.title == "ChatGPT" ? "ChatGPT" : "ChatGPT · \(activity.title)",
                running: true,
                completed: 0,
                inProgress: 0,
                total: 0,
                step: 0,
                lastActive: Date(),
                turnStartedAt: activity.startedAt
            )
            newTasks[chatGPTKey] = task
            all.append(task)

        case .keepRunning:
            // 日志轮转掉了 start 行，但还没看到对应的 complete：保留运行态。
            if let previous = previousChatGPT, previous.running {
                let kept = HarnessTask(
                    id: chatGPTKey,
                    source: .chatgpt,
                    title: previous.title,
                    running: true,
                    completed: previous.completed,
                    inProgress: previous.inProgress,
                    total: previous.total,
                    step: previous.step,
                    lastActive: Date(),
                    turnStartedAt: previous.turnStartedAt
                )
                newTasks[chatGPTKey] = kept
                all.append(kept)
            }

        case .idle:
            if let previous = previousChatGPT, previous.running {
                let idle = HarnessTask(
                    id: chatGPTKey,
                    source: .chatgpt,
                    title: previous.title,
                    running: false,
                    completed: previous.completed,
                    inProgress: previous.inProgress,
                    total: previous.total,
                    step: previous.step,
                    lastActive: previous.lastActive,
                    turnStartedAt: previous.turnStartedAt
                )
                newTasks[chatGPTKey] = idle
                all.append(idle)
            }

        case .unavailable:
            // 读不到日志时保持原状，别把一次锁库当成完成。
            if let previous = previousChatGPT, previous.running {
                newTasks[chatGPTKey] = previous
                all.append(previous)
            }
        }

        // 运行中的排在前面，同状态按最近活跃时间倒序
        all.sort { lhs, rhs in
            lhs.running == rhs.running ? lhs.lastActive > rhs.lastActive : lhs.running
        }
        return Result(mtimes: newMtimes, tasks: newTasks, ordered: all)
    }

    private static func parse(_ url: URL) -> HarnessTask? {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let record = root["record"] as? [String: Any],
              let rows = record["rows"] as? [String: Any] else { return nil }

        func value(_ key: String) -> Any? {
            (rows[key] as? [String: Any])?["val"]
        }

        let title = ((value("title") as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let approval = value("approvalState") as? [String: Any]
        let boundary = value("turnBoundary") as? [String: Any]
        let running = (approval?["turnOpen"] as? Bool ?? false)
            || (boundary?["openTurnStartSeq"] as? NSNumber != nil)

        let stats = value("sessionStats") as? [String: Any]
        let openStep = stats?["openStep"] as? [String: Any]
        let step = (openStep?["step"] as? NSNumber)?.intValue ?? 0

        var completed = 0
        var inProgress = 0
        var total = 0
        if let todos = value("todos") as? [[String: Any]] {
            total = todos.count
            for todo in todos {
                switch todo["status"] as? String {
                case "completed": completed += 1
                case "in_progress": inProgress += 1
                default: break
                }
            }
        }

        let meta = value("sessionListMetadata") as? [String: Any]
        let stamp = (meta?["lastPromptAt"] as? NSNumber)?.doubleValue ?? 0
        let lastActive = Date(timeIntervalSince1970: stamp / 1000)
        // lastPromptAt 就是当前 turn 的起点；openStep.startTime 是当前 step 的起点，
        // 每个 step 都会重置，不能用来估算整轮进度。
        let turnStartedAt = stamp > 0 ? lastActive : nil

        return HarnessTask(
            id: url.deletingPathExtension().lastPathComponent,
            source: .dsh,
            title: title,
            running: running,
            completed: completed,
            inProgress: inProgress,
            total: total,
            step: step,
            lastActive: lastActive,
            turnStartedAt: turnStartedAt
        )
    }
}
