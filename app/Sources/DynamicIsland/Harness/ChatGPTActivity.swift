import AppKit
import Foundation
import SQLite3

/// ChatGPT 桌面端（Codex 内核）当前正在运行的 turn。
struct ChatGPTActivity {
    let title: String
    let startedAt: Date
}

/// 从主线程取到的 ChatGPT.app 状态；扫描在后台队列跑，不能在那里碰 AppKit。
struct ChatGPTAppInfo {
    let running: Bool
    let launchDate: Date?
}

/// 一次探测的结果。keepRunning 用于 start 行已被日志轮转掉、但还没看到
/// 对应 complete 的情况；unavailable 表示数据库读失败，不能据此判定完成。
enum ChatGPTState {
    case running(ChatGPTActivity)
    case keepRunning
    case idle
    case unavailable
}

/// 读取 Codex app-server 的事件日志，判断 ChatGPT 是否有 turn 正在生成。
///
/// ChatGPT 桌面端把事件写进 ~/.codex/logs_2.sqlite 的 logs 表，其中
/// codex_app_server::outgoing_message 行会依次出现 turn/started 和
/// turn/completed。只读这个库，不碰 Codex 的会话数据。
enum ChatGPTScanner {
    private static var lastStartID: Int64?
    private static var lastStartDate: Date?
    private static var lastPID: pid_t?

    static func probe(now: Date = Date(), appInfo: ChatGPTAppInfo? = nil) -> ChatGPTState {
        let info: ChatGPTAppInfo
        if let appInfo {
            info = appInfo
        } else if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").first {
            if lastPID != app.processIdentifier {
                lastPID = app.processIdentifier
                lastStartID = nil
                lastStartDate = nil
            }
            info = ChatGPTAppInfo(running: true, launchDate: app.launchDate)
        } else {
            info = ChatGPTAppInfo(running: false, launchDate: nil)
            lastPID = nil
        }
        // 应用没开就不可能有 turn；顺便把上一次运行留下的 start 状态清掉。
        guard info.running else {
            lastStartID = nil
            lastStartDate = nil
            return .idle
        }

        let home = FileManager.default.homeDirectoryForCurrentUser
        let logsPath = home.appendingPathComponent(".codex/logs_2.sqlite").path
        guard let logs = SQLiteHandle(path: logsPath) else { return .unavailable }
        logs.busyTimeout(150)

        let startQuery = logs.lastTurnEvent("turn/started")
        let completeQuery = logs.lastTurnEvent("turn/completed")
        // 读失败不能当成「没有事件」，否则一次瞬时锁库就会误报任务完成。
        if case .failed = startQuery { return .unavailable }
        if case .failed = completeQuery { return .unavailable }

        let start = startQuery.event
        let complete = completeQuery.event

        // 日志表被 Codex 整体清空时，不能拿旧的 start id 一直挂着；
        // 刚启动或刚轮转的库里没有任何活动，就是空闲。
        if startQuery.isNone, completeQuery.isNone, !logs.hasAnyLogRows() {
            lastStartID = nil
            lastStartDate = nil
            return .idle
        }

        // 上一次启动前留下的 start 事件不算当前这一轮。
        if let start, let launchedAt = info.launchDate, start.date < launchedAt.addingTimeInterval(-5) {
            lastStartID = nil
            lastStartDate = nil
            return .idle
        }

        if let start {
            lastStartID = start.id
            lastStartDate = start.date
            if let complete, complete.id > start.id { return .idle }
            let age = now.timeIntervalSince(start.date)
            guard age >= 0, age < 60 * 60 else { return .idle }
            return .running(ChatGPTActivity(title: currentTitle(), startedAt: start.date))
        }

        // start 行可能已经被日志轮转掉；用最近一次看到的 start id 判断 complete。
        guard let knownStartID = lastStartID, let knownStartDate = lastStartDate else {
            return .idle
        }
        if let complete, complete.id > knownStartID { return .idle }
        let age = now.timeIntervalSince(knownStartDate)
        guard age >= 0, age < 60 * 60 else { return .idle }
        return .keepRunning
    }

    private static func currentTitle() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let catalogPath = home.appendingPathComponent(".codex/sqlite/codex.db").path
        guard let catalog = SQLiteHandle(path: catalogPath),
              let latest = catalog.latestThreadTitle() else { return "ChatGPT" }
        let trimmed = latest.trimmingCharacters(in: .whitespacesAndNewlines)
        return sanitize(trimmed.isEmpty ? "ChatGPT" : trimmed)
    }

    private static func sanitize(_ text: String) -> String {
        let oneLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(separator: " ")
        if oneLine.count > 60 { return String(oneLine.prefix(60)) + "…" }
        return oneLine
    }
}

private enum EventQuery {
    case event(id: Int64, date: Date)
    case none
    case failed

    var event: (id: Int64, date: Date)? {
        if case .event(let id, let date) = self { return (id, date) }
        return nil
    }

    var isNone: Bool {
        if case .none = self { return true }
        return false
    }
}

/// 只读 SQLite 句柄，避免把 sqlite3 的 C 指针散落到业务代码里。
private final class SQLiteHandle {
    private var db: OpaquePointer?

    init?(path: String) {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            db = nil
            return nil
        }
    }

    deinit { sqlite3_close(db) }

    func busyTimeout(_ milliseconds: Int32) {
        sqlite3_busy_timeout(db, milliseconds)
    }

    /// 最近一条 turn/started 或 turn/completed 的 id 与时间。
    func lastTurnEvent(_ kind: String) -> EventQuery {
        let sql = """
        SELECT id, ts, ts_nanos FROM logs
        WHERE target = ? AND feedback_log_body LIKE ?
        ORDER BY id DESC LIMIT 1
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return .failed }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, "codex_app_server::outgoing_message", -1, SQLITE_TRANSIENT)
        let pattern = "%app-server event: \(kind)%"
        sqlite3_bind_text(statement, 2, pattern, -1, SQLITE_TRANSIENT)
        let rc = sqlite3_step(statement)
        if rc == SQLITE_DONE { return .none }
        guard rc == SQLITE_ROW else { return .failed }
        let id = sqlite3_column_int64(statement, 0)
        let seconds = sqlite3_column_int64(statement, 1)
        let nanos = sqlite3_column_int64(statement, 2)
        return .event(id: id, date: Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1_000_000_000))
    }

    /// 日志表是否还有任何行。Codex 会在库变大时整体清空，清空后旧 start 不能继续算运行中。
    func hasAnyLogRows() -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM logs LIMIT 1", -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW
    }

    /// 最近创建/更新的 Codex 会话标题。ChatGPT 新建 turn 时会同步写这里。
    func latestThreadTitle() -> String? {
        let sql = """
        SELECT display_title FROM local_thread_catalog
        WHERE missing_candidate = 0 AND display_title <> ''
        ORDER BY source_updated_at DESC LIMIT 1
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        guard let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
