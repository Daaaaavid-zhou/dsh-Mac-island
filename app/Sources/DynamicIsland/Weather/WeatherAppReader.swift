import AppKit
import ApplicationServices
import Foundation

/// 从系统「天气」App（com.apple.weather）的辅助功能树里读取天气数据。
/// 这是本机唯一可用的「官方天气」来源：WeatherKit 需要开发者账号与 entitlement，
/// WeatherKit API 需要 JWT，所以走系统 App 已经渲染好的界面文本。
struct WeatherReadError: Error {
    let message: String
}

struct OfficialWeather {
    struct Day {
        let label: String
        let condition: String
        let precip: Int
        let high: Double
        let low: Double
    }

    let place: String
    let temperature: Double
    let condition: String
    let high: Double
    let low: Double
    let feelsLike: Double
    let humidity: Int
    let windLevel: Int
    let precipMM: Double
    let days: [Day]
    let alert: WeatherAlert?
}

enum WeatherAppReader {
    private static let bundleID = "com.apple.weather"
    private static var askedForAccessibility = false
    /// 我们自己拉起来的天气实例。系统天气偶尔会停在「没有窗口」的状态（AX 的 windows 只返回 App 自身），
    /// 复用这种实例永远读不到内容，所以记住自己开的那个，失效时退出重开。
    private static var ownedPid: pid_t?

    /// 读取一次系统天气。阻塞调用，放到后台队列执行。
    static func read() -> Result<OfficialWeather, WeatherReadError> {
        guard ensureAccessibility() else {
            return .failure(WeatherReadError(message: "需要辅助功能权限才能读取系统天气"))
        }
        guard let app = ensureRunning() else {
            return .failure(WeatherReadError(message: "没能打开系统「天气」App"))
        }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var lastTexts: [String] = []
        var lastTitle: String?

        for attempt in 0..<32 {
            let snapshot = scrape(axApp)
            lastTitle = snapshot.title ?? lastTitle
            lastTexts = snapshot.texts
            if let weather = parse(snapshot: snapshot) {
                return .success(weather)
            }
            // 前 3 秒的窗口可能还没建出来，之后放慢轮询
            usleep(attempt < 12 ? 250_000 : 600_000)
        }

        DebugLog.line("weather reader: no usable data, title=\(lastTitle ?? "-") texts=\(lastTexts.count)")
        return .failure(WeatherReadError(message: "系统天气里还没读到数据"))
    }

    // MARK: - 启动与辅助功能

    private static func ensureAccessibility() -> Bool {
        if AXIsProcessTrusted() { return true }
        if !askedForAccessibility {
            askedForAccessibility = true
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    private static func ensureRunning() -> NSRunningApplication? {
        if let running = usableInstance() { return running }

        // 没有可读窗口的实例：如果是我们自己开的就先退出，避免越积越多
        if let pid = ownedPid, let old = NSRunningApplication(processIdentifier: pid), !old.isTerminated {
            old.terminate()
            usleep(400_000)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // -n 起新实例：复用已在跑的实例经常拿到「无窗口」的状态；
        // -gj 隐藏启动，不抢用户焦点，但窗口依然会建出来。
        process.arguments = ["-n", "-gj", "-a", "Weather"]
        try? process.run()
        process.waitUntilExit()

        for _ in 0..<40 {
            if let running = usableInstance() { return running }
            usleep(250_000)
        }
        return nil
    }

    /// 找一个真的有窗口（AXWindow）的天气实例；已经存在的用户实例优先复用，不抢。
    private static func usableInstance() -> NSRunningApplication? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .sorted { lhs, _ in lhs.processIdentifier == ownedPid }
        for app in apps where !app.isTerminated {
            if hasRealWindow(app.processIdentifier) {
                ownedPid = app.processIdentifier
                return app
            }
        }
        return nil
    }

    private static func hasRealWindow(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        guard let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return false }
        return windows.contains { (value($0, kAXRoleAttribute) as? String) == "AXWindow" }
    }

    // MARK: - 读取辅助功能树

    private struct Snapshot {
        var title: String?
        var texts: [String]
    }

    private static func scrape(_ app: AXUIElement) -> Snapshot {
        var texts: [String] = []
        var seen = Set<String>()
        var budget = 5000
        var windowTitle: String?

        let windows = (value(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        if let window = windows.first(where: { (value($0, kAXRoleAttribute) as? String) == "AXWindow" }) {
            windowTitle = value(window, kAXTitleAttribute) as? String
            walk(window, depth: 0, budget: &budget, texts: &texts, seen: &seen)
        } else {
            walk(app, depth: 0, budget: &budget, texts: &texts, seen: &seen)
        }

        // 窗口标题（例如「武汉市」）也当作候选文本，方便没有窗口标题时兜底
        if let windowTitle, !windowTitle.isEmpty, seen.insert(windowTitle).inserted {
            texts.append(windowTitle)
        }
        return Snapshot(title: windowTitle, texts: texts)
    }

    private static func walk(_ element: AXUIElement, depth: Int, budget: inout Int,
                             texts: inout [String], seen: inout Set<String>) {
        guard budget > 0, depth < 16 else { return }
        budget -= 1

        let role = (value(element, kAXRoleAttribute) as? String) ?? ""
        let skipped: Set<String> = [
            "AXMenuBar", "AXMenuBarItem", "AXMenu", "AXMenuItem", "AXScrollBar",
            "AXSplitter", "AXWindow", "AXApplication"
        ]

        if !skipped.contains(role) && role != "AXWindow" {
            for attribute in [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute] {
                guard let raw = value(element, attribute) else { continue }
                guard let string = raw as? String else { continue }
                let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, text.count <= 320 else { continue }
                if seen.insert(text).inserted {
                    texts.append(text)
                }
            }
        }

        guard let children = value(element, kAXChildrenAttribute) as? [AXUIElement] else { return }
        for child in children {
            walk(child, depth: depth + 1, budget: &budget, texts: &texts, seen: &seen)
        }
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var result: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    // MARK: - 文本解析

    private static let summaryRegex = try! NSRegularExpression(
        pattern: "^(.+?)\\s*[,，]\\s*(-?\\d+)摄氏度\\s*[,，]\\s*(.+?)\\s*[,，]\\s*最高：(-?\\d+)摄氏度\\s*[,，]\\s*最低：(-?\\d+)摄氏度$"
    )
    private static let dayRegex = try! NSRegularExpression(
        pattern: "^(今天|明天|星期[一二三四五六日天])\\s*[,，]\\s*(.+?)\\s*[,，]\\s*最高温(-?\\d+)，最低温(-?\\d+)$"
    )

    private static func parse(snapshot: Snapshot) -> OfficialWeather? {
        var summary: (place: String, temp: Double, condition: String, high: Double, low: Double)?
        var days: [OfficialWeather.Day] = []
        var feelsLike: Double?
        var humidity: Int?
        var windLevel: Int?
        var precipMM: Double?
        var alert: WeatherAlert?

        for text in snapshot.texts {
            if summary == nil, let match = firstMatch(summaryRegex, text), match.count == 5 {
                summary = (
                    match[0],
                    Double(match[1]) ?? 0,
                    match[2],
                    Double(match[3]) ?? 0,
                    Double(match[4]) ?? 0
                )
                continue
            }

            if let match = firstMatch(dayRegex, text), match.count == 4 {
                let middle = match[1]
                var condition = ""
                var precip = 0
                for part in middle.components(separatedBy: ",") {
                    let piece = part.trimmingCharacters(in: .whitespaces)
                    if let chance = firstMatch("降雨概率(\\d+)%", piece), let value = Int(chance.first ?? "0") {
                        precip = value
                    } else if !piece.isEmpty, !piece.contains("降水") {
                        condition = condition.isEmpty ? piece : condition
                    }
                }
                days.append(OfficialWeather.Day(
                    label: match[0],
                    condition: condition,
                    precip: precip,
                    high: Double(match[2]) ?? 0,
                    low: Double(match[3]) ?? 0
                ))
                continue
            }

            if text.hasPrefix("体感温度、") {
                if let match = firstMatch("体感温度、(-?\\d+)°", text) { feelsLike = Double(match.first ?? "") }
                continue
            }
            if text.hasPrefix("湿度、") {
                if let match = firstMatch("湿度、(\\d+)%", text) { humidity = Int(match.first ?? "") }
                continue
            }
            if text.hasPrefix("风、") || text.hasPrefix("风，") {
                if let match = firstMatch("风速为风力(\\d+)级", text) { windLevel = Int(match.first ?? "") }
                continue
            }
            if text.hasPrefix("降水、") {
                if let match = firstMatch("降水、([\\d.]+)毫米", text) { precipMM = Double(match.first ?? "") }
                continue
            }

            if alert == nil, text.contains("预警"), text.count <= 60,
               ["红色", "橙色", "黄色", "蓝色"].contains(where: { text.contains($0) }) {
                alert = WeatherAlert.parse(text: text)
            }
        }

        guard let summary else { return nil }

        let place = (snapshot.title ?? summary.place)
            .replacingOccurrences(of: "市", with: "")
            .trimmingCharacters(in: .whitespaces)

        return OfficialWeather(
            place: place.isEmpty ? summary.place : place,
            temperature: summary.temp,
            condition: summary.condition,
            high: summary.high,
            low: summary.low,
            feelsLike: feelsLike ?? summary.temp,
            humidity: humidity ?? 0,
            windLevel: windLevel ?? 0,
            precipMM: precipMM ?? 0,
            days: days,
            alert: alert
        )
    }

    /// 返回第一个匹配的所有捕获组（不含整段匹配）。
    private static func firstMatch(_ regex: NSRegularExpression, _ text: String) -> [String]? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        var groups: [String] = []
        for index in 1..<match.numberOfRanges {
            let groupRange = match.range(at: index)
            guard groupRange.location != NSNotFound, let swiftRange = Range(groupRange, in: text) else {
                groups.append("")
                continue
            }
            groups.append(String(text[swiftRange]))
        }
        return groups
    }

    private static func firstMatch(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        return firstMatch(regex, text)
    }
}