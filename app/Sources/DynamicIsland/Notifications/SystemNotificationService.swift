import AppKit
import ApplicationServices
import Combine
import Foundation
import SQLite3

/// 灵动岛里的一条消息。只存在内存里，不写日志、不落盘。
struct IslandMessage: Identifiable, Equatable {
    let id: Int64
    let bundleID: String
    let appName: String
    let title: String
    let body: String
}

/// 同一应用的消息归为一组，最新一条排最前。
struct IslandNotificationGroup: Identifiable, Equatable {
    var id: String { bundleID }
    let bundleID: String
    let appName: String
    var messages: [IslandMessage]
}

enum NotificationReadiness: Equatable {
    case ready
    case needsDiskAccess
    case needsAccessibility
    case needsBoth

    var isReady: Bool { self == .ready }
    var needsDisk: Bool { self == .needsDiskAccess || self == .needsBoth }
    var needsAX: Bool { self == .needsAccessibility || self == .needsBoth }
}

/// 设置页里可以单独开关的通知来源。
struct NotificationAppSource: Identifiable, Equatable {
    let id: String
    let name: String
}

private let notificationSQLiteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 只读系统通知数据库里的新增记录。完全磁盘访问未授权时不会退回去读别的文件，
/// 也不会弹出系统权限对话框；由控制器在岛里显示一次说明。
@MainActor
final class SystemNotificationService: ObservableObject {
    static let shared = SystemNotificationService()

    /// 首批支持的应用。数据库里的 identifier 大小写并不统一（微信实际存的是小写），统一小写比较。
    static let supportedSources: [NotificationAppSource] = [
        NotificationAppSource(id: "com.tencent.xinwechat", name: "微信"),
        NotificationAppSource(id: "com.tencent.qq", name: "QQ"),
        NotificationAppSource(id: "com.apple.mail", name: "邮件")
    ]
    static let supportedApps: [String: String] = Dictionary(
        uniqueKeysWithValues: supportedSources.map { ($0.id, $0.name) }
    )

    @Published private(set) var readiness: NotificationReadiness = .needsBoth
    /// 「岛内通知」开关。默认开启；关闭后新通知留在系统里，不再进入岛内队列。
    @Published private(set) var inIslandEnabled: Bool
    /// 单独关闭的应用来源。只保存禁用项，默认三个来源全部开启。
    @Published private(set) var disabledAppIDs: Set<String>

    /// 新消息回调，只在主线程调用。
    /// 返回是否在岛里展示；返回 false 时不要动系统横幅，避免消息被吞掉。
    var onMessage: ((IslandMessage) -> Bool)?
    /// 权限状态变化，只在主线程调用。
    var onReadinessChange: ((NotificationReadiness) -> Void)?
    /// 「岛内通知」开关变化，只在主线程调用。
    var onInIslandEnabledChange: ((Bool) -> Void)?
    /// 单个应用通知开关变化，只在主线程调用。
    var onAppEnabledChange: ((String, Bool) -> Void)?

    private var db: OpaquePointer?
    private var timer: Timer?
    private var lastRecordID: Int64?
    private var wasReady = false
    private let banners = SystemBannerSuppressor()
    private var started = false
    private static let inIslandEnabledKey = "island.notifications.inIslandEnabled"
    private static let disabledAppsKey = "island.notifications.disabledApps"

    var databasePath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return home + "/Library/Group Containers/group.com.apple.usernoted/db2/db"
    }

    private init() {
        inIslandEnabled = (UserDefaults.standard.object(forKey: Self.inIslandEnabledKey) as? Bool) ?? true
        let stored = UserDefaults.standard.stringArray(forKey: Self.disabledAppsKey) ?? []
        disabledAppIDs = Set(stored.map { $0.lowercased() }).intersection(Self.supportedApps.keys)
    }

    func setInIslandEnabled(_ enabled: Bool) {
        guard enabled != inIslandEnabled else { return }
        inIslandEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.inIslandEnabledKey)
        DebugLog.line("notification in-island enabled=\(enabled)")
        onInIslandEnabledChange?(enabled)
    }

    func isAppEnabled(_ bundleID: String) -> Bool {
        !disabledAppIDs.contains(bundleID.lowercased())
    }

    var hasAnyEnabledApp: Bool {
        Self.supportedSources.contains { isAppEnabled($0.id) }
    }

    var enabledAppCount: Int {
        Self.supportedSources.filter { isAppEnabled($0.id) }.count
    }

    /// 关闭某个来源后，不再接管它的新通知；已上岛和暂存的该应用消息立即撤下。
    func setAppEnabled(_ bundleID: String, _ enabled: Bool) {
        let id = bundleID.lowercased()
        guard Self.supportedApps[id] != nil, isAppEnabled(id) != enabled else { return }
        var next = disabledAppIDs
        if enabled {
            next.remove(id)
        } else {
            next.insert(id)
        }
        disabledAppIDs = next
        UserDefaults.standard.set(next.sorted(), forKey: Self.disabledAppsKey)
        DebugLog.line("notification app enabled=\(enabled) bundle=\(id)")
        onAppEnabledChange?(id, enabled)
    }

    func start() {
        guard !started else { return }
        started = true
        // 合成演示不读取真实数据库、不请求权限，也不碰系统横幅。
        if ProcessInfo.processInfo.environment["ISLAND_NOTIFY_DEMO"]?.isEmpty == false {
            readiness = .ready
            runSyntheticDemoIfRequested()
            return
        }
        // 只在首次启动时请求辅助功能授权；拒绝后不反复弹系统对话框，改由岛内说明引导。
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
        runSyntheticDemoIfRequested()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        banners.stop()
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
        started = false
    }

    /// 用户点岛里的「打开系统设置」时调用；返回是否成功发出打开请求。
    @discardableResult
    func openRequiredSettings() -> Bool {
        let pane = readiness.needsDisk ? "Privacy_AllFiles" : "Privacy_Accessibility"
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return false }
        return NSWorkspace.shared.open(url)
    }

    private func updateReadiness(_ next: NotificationReadiness) {
        guard next != readiness || next.isReady != wasReady else { return }
        readiness = next
        onReadinessChange?(next)
        DebugLog.line("notifications readiness=\(String(describing: next))")
    }

    private func tick() {
        let axReady = AXIsProcessTrusted()
        let opened = openDatabaseIfNeeded()
        let next: NotificationReadiness
        switch (opened, axReady) {
        case (true, true): next = .ready
        case (true, false): next = .needsAccessibility
        case (false, true): next = .needsDiskAccess
        case (false, false): next = .needsBoth
        }
        updateReadiness(next)
        guard next.isReady else {
            wasReady = false
            banners.stop()
            return
        }
        if !wasReady {
            wasReady = true
            lastRecordID = currentMaxRecordID()
        }
        pollNewRecords()
    }

    private func openDatabaseIfNeeded() -> Bool {
        if db != nil { return true }
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(databasePath, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard rc == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            return false
        }
        sqlite3_busy_timeout(handle, 80)
        db = handle
        return true
    }

    private func currentMaxRecordID() -> Int64? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(rec_id), 0) FROM record", -1, &stmt, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private func pollNewRecords() {
        guard let db, let baseline = lastRecordID else { return }
        // 支持的三个 identifier 直接内联在 SQL 里，都是本文件的常量，不接受外部输入。
        let sql = """
        SELECT r.rec_id, a.identifier, r.data
        FROM record r JOIN app a ON a.app_id = r.app_id
        WHERE r.rec_id > ? AND lower(a.identifier) IN ('com.tencent.xinwechat', 'com.tencent.qq', 'com.apple.mail')
        ORDER BY r.rec_id ASC
        LIMIT 40
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, baseline)
        var parsed: [IslandMessage] = []
        var highest = baseline
        while sqlite3_step(stmt) == SQLITE_ROW {
            let recID = sqlite3_column_int64(stmt, 0)
            guard let identC = sqlite3_column_text(stmt, 1) else { continue }
            let ident = String(cString: identC)
            let lowered = ident.lowercased()
            guard let appName = Self.supportedApps[lowered] else { continue }
            let count = Int(sqlite3_column_bytes(stmt, 2))
            guard count > 0, let blob = sqlite3_column_blob(stmt, 2) else { continue }
            let data = Data(bytes: blob, count: count)
            guard let message = Self.parse(record: recID, data: data, bundleID: lowered, appName: appName) else { continue }
            parsed.append(message)
            highest = max(highest, recID)
        }
        lastRecordID = highest
        for message in parsed {
            guard isAppEnabled(message.bundleID) else { continue }
            if onMessage?(message) == true {
                banners.expect(title: message.title, body: message.body)
            }
        }
    }

    private static func parse(record: Int64, data: Data, bundleID: String, appName: String) -> IslandMessage? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let root = plist as? [String: Any],
              let req = root["req"] as? [String: Any] else { return nil }
        func text(_ key: String) -> String {
            (req[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let title = text("titl")
        let subtitle = text("subt")
        let body = text("body")
        guard !title.isEmpty || !body.isEmpty else { return nil }
        // subtitle 常常是群名 / 发件人补充，正文里没有再单独占一行时放到摘要前面。
        let summary: String
        if subtitle.isEmpty || subtitle == title { summary = body }
        else if body.isEmpty { summary = subtitle }
        else if body.hasPrefix(subtitle) { summary = body }
        else { summary = subtitle + " · " + body }
        return IslandMessage(
            id: record,
            bundleID: bundleID,
            appName: appName,
            title: title.isEmpty ? appName : title,
            body: summary.isEmpty ? (subtitle.isEmpty ? "新消息" : subtitle) : summary
        )
    }
}

/// 把系统右上角的横幅自动收起，避免与岛里的队列双弹。
/// 用 Notification Center 的可访问性自定义“关闭”动作；必须已授予辅助功能权限。
@MainActor
final class SystemBannerSuppressor {
    private struct Expected {
        let title: String
        let body: String
        let expiresAt: TimeInterval
    }

    private var timer: Timer?
    private var expected: [Expected] = []
    private var polls = 0

    func expect(title: String, body: String) {
        let normalizedTitle = Self.normalize(title)
        let normalizedBody = Self.normalize(body)
        expected.append(Expected(
            title: normalizedTitle,
            body: normalizedBody,
            expiresAt: Date().timeIntervalSinceReferenceDate + 6
        ))
        ensureTimer()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        expected.removeAll()
        polls = 0
    }

    private func ensureTimer() {
        guard timer == nil else { return }
        // 16ms 一次，在系统横幅刚进入可访问性树的下一帧就执行关闭。
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard AXIsProcessTrusted() else { stop(); return }
        let now = Date().timeIntervalSinceReferenceDate
        expected.removeAll { $0.expiresAt < now }
        guard !expected.isEmpty else { stop(); return }
        polls += 1
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return }
        let app = AXUIElementCreateApplication(running.processIdentifier)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else { return }
        var banners: [AXUIElement] = []
        for window in windows { Self.collectBanners(window, depth: 0, into: &banners) }
        guard !banners.isEmpty else { return }

        var remaining = expected
        for banner in banners {
            let texts = Self.texts(in: banner)
            let title = Self.normalize(texts.title)
            let body = Self.normalize(texts.body)
            guard let index = remaining.firstIndex(where: { item in
                if !item.title.isEmpty { return item.title == title || (!body.isEmpty && item.body == body) }
                return !item.body.isEmpty && item.body == body
            }) else { continue }
            let closeName = Self.closeActionName(for: banner)
            guard let closeName else { continue }
            let rc = AXUIElementPerformAction(banner, closeName as CFString)
            if rc == .success {
                DebugLog.line("notification banner closed after \(polls) polls")
                remaining.remove(at: index)
            } else {
                DebugLog.line("notification banner close failed rc=\(rc.rawValue)")
            }
        }
        expected = remaining
        if expected.isEmpty { stop() }
    }

    private static func collectBanners(_ el: AXUIElement, depth: Int, into result: inout [AXUIElement]) {
        if depth > 10 || result.count >= 8 { return }
        if stringAttr(el, kAXSubroleAttribute) == "AXNotificationCenterBanner" {
            result.append(el)
            return
        }
        guard let children = valueAttr(el, kAXChildrenAttribute) as? [AXUIElement] else { return }
        for child in children { collectBanners(child, depth: depth + 1, into: &result) }
    }

    private static func texts(in banner: AXUIElement) -> (title: String, body: String) {
        var title = ""
        var body = ""
        func walk(_ el: AXUIElement, _ depth: Int) {
            if depth > 4 { return }
            let ident = stringAttr(el, kAXIdentifierAttribute)
            let value = valueAttr(el, kAXValueAttribute) as? String ?? ""
            if ident == "title", title.isEmpty { title = value }
            if ident == "body", body.isEmpty { body = value }
            if let children = valueAttr(el, kAXChildrenAttribute) as? [AXUIElement] {
                for child in children { walk(child, depth + 1) }
            }
        }
        walk(banner, 0)
        return (title, body)
    }

    private static func closeActionName(for el: AXUIElement) -> String? {
        var names: CFArray?
        guard AXUIElementCopyActionNames(el, &names) == .success else { return nil }
        return (names as? [String])?.first { $0.contains("关闭") }
    }

    private static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func valueAttr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success ? value : nil
    }

    private static func stringAttr(_ el: AXUIElement, _ name: String) -> String {
        valueAttr(el, name) as? String ?? ""
    }
}

/// 界面测试用的合成消息注入；只有显式设置环境变量才启用，不读取真实通知。
@MainActor
extension SystemNotificationService {
    func runSyntheticDemoIfRequested() {
        guard let spec = ProcessInfo.processInfo.environment["ISLAND_NOTIFY_DEMO"], !spec.isEmpty else { return }
        let parts = spec.split(separator: ",").map(String.init)
        var delay = 0.3
        for part in parts {
            let fields = part.split(separator: ":", maxSplits: 2).map(String.init)
            guard fields.count == 3 else { continue }
            let app: (String, String)
            switch fields[0] {
            case "wechat": app = ("com.tencent.xinwechat", "微信")
            case "qq": app = ("com.tencent.qq", "QQ")
            default: app = ("com.apple.mail", "邮件")
            }
            let message = IslandMessage(id: Int64(900_000 + Int(delay * 1000)), bundleID: app.0, appName: app.1, title: fields[1], body: fields[2])
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                Task { @MainActor in _ = self?.onMessage?(message) }
            }
            delay += 0.62
        }
    }
}
