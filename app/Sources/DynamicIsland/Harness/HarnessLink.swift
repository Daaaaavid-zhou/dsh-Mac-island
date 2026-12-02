import AppKit
import ApplicationServices

/// 从岛上跳到 DSH。
///
/// DSH 桌面端只注册了 dsh://open 这一个深链，它只会聚焦主窗口，不能按会话跳转。
/// 所以这里先聚焦主窗口，再用 macOS 辅助功能在左侧会话列表里按标题点对应那一行。
/// 第一次使用会触发系统的「辅助功能」授权，授权后按构建证书稳定保留。
@MainActor
enum HarnessLink {
    static let bundleID = "com.deepseek.dsh"

    /// 非激活面板上同一次点击可能被 SwiftUI 识别两次；同标题 0.5 秒内只处理一次。
    private static var lastOpenTitle: String?
    private static var lastOpenAt = Date.distantPast

    static func focus() {
        if let url = URL(string: "dsh://open") {
            NSWorkspace.shared.open(url)
        }
        // dsh://open 已经会聚焦；这里再激活一次，避免 URL 被系统吞掉时没反应。
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate(
            options: [.activateIgnoringOtherApps, .activateAllWindows]
        )
    }

    /// 按任务来源打开对应软件。
    static func open(task: HarnessTask) {
        open(title: task.title, lastActive: task.lastActive, source: task.source)
    }

    static func open(title: String, lastActive: Date? = nil, source: HarnessTaskSource = .dsh) {
        switch source {
        case .dsh:
            openSession(title: title, lastActive: lastActive)
        case .chatgpt:
            focusChatGPT()
        }
    }

    /// ChatGPT 桌面端没有按线程跳转的深链，聚焦到应用即可。
    static func focusChatGPT() {
        let id = "com.openai.codex"
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
            app.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// 聚焦 DSH，并尽量切到 title 对应的会话。
    /// 没有辅助功能权限时只聚焦主窗口，同时弹出系统授权提示。
    static func openSession(title: String, lastActive: Date? = nil) {
        let now = Date()
        if title == lastOpenTitle, now.timeIntervalSince(lastOpenAt) < 0.5 {
            DebugLog.line("session jump: debounced duplicate title=\(title)")
            return
        }
        lastOpenTitle = title
        lastOpenAt = now
        focus()
        guard !title.isEmpty else { return }
        guard AXIsProcessTrusted() else {
            DebugLog.line("session jump: accessibility not trusted, requesting")
            requestAccessibility()
            return
        }
        // 等窗口激活、侧边栏 AX 树更新后再点会话行。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            selectSession(title: title, lastActive: lastActive)
        }
    }

    private static func requestAccessibility() {
        NSApp.activate(ignoringOtherApps: true)
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - AX

    private static func selectSession(title: String, lastActive: Date?) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            DebugLog.line("session jump: DSH not running")
            return
        }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        // Chromium 默认只在有辅助功能客户端时构建完整 AX 树；先打开 manual accessibility。
        _ = AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        guard let outline = findSessionOutline(axApp, depth: 0) else {
            DebugLog.line("session jump: sidebar outline not found")
            return
        }

        let all = allRows(outline)
        let classed = all.filter { hasSessionClass($0) }
        let rows = classed.isEmpty ? all.filter { !isProjectRow($0) } : classed
        let target = normalize(title)
        guard !target.isEmpty else { return }

        let expectedAge = lastActive.map { max(0, Date().timeIntervalSince($0)) } ?? 0
        var exact: [(row: AXUIElement, title: String, delta: TimeInterval)] = []
        var prefix: [(row: AXUIElement, title: String, delta: TimeInterval)] = []
        var contains: [(row: AXUIElement, title: String, delta: TimeInterval)] = []

        for row in rows {
            let raw = string(row, kAXTitleAttribute)
            let normalized = normalize(raw)
            guard !normalized.isEmpty else { continue }
            let key = normalized.lowercased()
            let delta = abs(age(raw) - expectedAge)
            if key == target.lowercased() {
                exact.append((row, raw, delta))
            } else if normalized.hasSuffix("…"), key.hasPrefix(target.lowercased()) || target.lowercased().hasPrefix(key.dropLast()) {
                prefix.append((row, raw, delta))
            } else if key.count >= 4, key.hasPrefix(target.lowercased()) || target.lowercased().hasPrefix(key) {
                prefix.append((row, raw, delta))
            } else if target.count >= 4, key.contains(target.lowercased()) {
                contains.append((row, raw, delta))
            }
        }

        let pool: [(row: AXUIElement, title: String, delta: TimeInterval)] = {
            if !exact.isEmpty { return exact }
            if !prefix.isEmpty { return prefix }
            // 模糊包含只在唯一命中时采用，避免点到同名/相邻会话。
            return contains.count == 1 ? contains : []
        }()
        guard let best = pool.min(by: { $0.delta < $1.delta }) else {
            DebugLog.line("session jump: no row matches title=\(title)")
            return
        }

        let result = AXUIElementPerformAction(best.row, kAXPressAction as CFString)
        DebugLog.line("session jump: title=\(title) row=\(best.title) press=\(result.rawValue)")
    }

    private static func findSessionOutline(_ element: AXUIElement, depth: Int) -> AXUIElement? {
        if depth > 32 { return nil }
        if string(element, kAXRoleAttribute) == "AXOutline" {
            if string(element, kAXDescriptionAttribute) == "会话" {
                return element
            }
            // 不依赖中文描述：只要这个 outline 里有会话行，就用它。
            if allRows(element).contains(where: hasSessionClass) {
                return element
            }
        }
        for child in children(element) {
            if let found = findSessionOutline(child, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func allRows(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
        if depth > 12 { return [] }
        var rows: [AXUIElement] = string(element, kAXRoleAttribute) == "AXRow" ? [element] : []
        for child in children(element) {
            rows.append(contentsOf: allRows(child, depth: depth + 1))
        }
        return rows
    }

    private static func hasSessionClass(_ element: AXUIElement) -> Bool {
        let classes = (attribute(element, "AXDOMClassList") as? [String]) ?? []
        return classes.contains { $0.hasSuffix("sessionRow") }
    }

    private static func isProjectRow(_ element: AXUIElement) -> Bool {
        let classes = (attribute(element, "AXDOMClassList") as? [String]) ?? []
        return classes.contains { $0.hasSuffix("projectRow") }
    }

    /// 去掉「进行中」「N 个自动化任务」前缀和末尾的相对时间，只留会话名。
    private static func normalize(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["进行中 ", "等待中 ", "已完成 ", "运行中 ", "空闲 "] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
        }
        value = value.replacingOccurrences(
            of: #"^\d+\s*个自动化任务\s+"#,
            with: "",
            options: .regularExpression
        )
        value = value.replacingOccurrences(
            of: #"\s+\d+\s*(秒|分钟|小时|天|周|个月|月|年)前?$"#,
            with: "",
            options: .regularExpression
        )
        value = value.replacingOccurrences(of: #"\s+刚刚$"#, with: "", options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把「4分钟」「2小时」「1天」换成年月日之外的大致秒数，用来在同名会话里挑最近活跃的那条。
    private static func age(_ raw: String) -> TimeInterval {
        if raw.contains("刚刚") { return 0 }
        let pattern = #"(\d+)\s*(秒|分钟|小时|天|周|个月|月|年)前?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let numberRange = Range(match.range(at: 1), in: raw),
              let unitRange = Range(match.range(at: 2), in: raw),
              let number = Double(raw[numberRange]) else {
            return .greatestFiniteMagnitude
        }
        let unit: Double
        switch raw[unitRange] {
        case "秒": unit = 1
        case "分钟": unit = 60
        case "小时": unit = 3600
        case "天": unit = 86400
        case "周": unit = 604800
        case "个月", "月": unit = 2592000
        case "年": unit = 31536000
        default: unit = 1
        }
        return number * unit
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String {
        (attribute(element, name) as? String) ?? ""
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }
}
