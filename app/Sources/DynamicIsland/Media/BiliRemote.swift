import AppKit
import ApplicationServices

/// 哔哩哔哩桌面端的控制桥。
///
/// B站是 Electron 应用，播放器里的播放/暂停按钮和时间文本会暴露在辅助功能树里，
/// 所以暂停可以直接 AXPress；进度只读取展示，不提供 seek。
/// MediaRemote 在这台机器上读不到 B站，也不能 seek。
@MainActor
final class BiliRemote {
    static let shared = BiliRemote()
    static let bundleID = "com.bilibili.bilibiliPC"

    struct Snapshot {
        let elapsed: Double
        let duration: Double
    }

    private struct Target {
        let pid: pid_t
        let button: AXUIElement
        let row: AXUIElement
    }

    private var cached: Target?
    private var askedForAccessibility = false

    private init() {}


    /// 读一次当前播放位置和总时长；播放器不在或控件读不到时返回 nil。
    func snapshot() -> Snapshot? {
        guard let target = locate(), let row = validRow(target) else { return nil }
        let times = timeTexts(in: row)
        guard times.count >= 2,
              let duration = Self.seconds(times[times.count - 1]),
              let elapsed = Self.seconds(times[0]),
              duration > 0
        else { return nil }
        return Snapshot(elapsed: min(max(0, elapsed), duration), duration: duration)
    }

    /// 暂停 / 继续：AXPress 不需要把 B站切到前台。
    @discardableResult
    func toggle() -> Bool {
        // B站页面切换视频后，旧的 AX 元素可能还挂着；每次按下都重新定位，避免按到失效按钮。
        cached = nil
        guard let target = locate() else { return false }
        let result = AXUIElementPerformAction(target.button, kAXPressAction as CFString)
        if result != .success { cached = nil }
        return result == .success
    }



    // MARK: - 定位

    private func locate() -> Target? {
        guard ensureAccessibility() else { return nil }
        if let cached, cached.pid == currentPID(), validRow(cached) != nil {
            return cached
        }
        cached = nil
        guard let pid = currentPID(),
              let window = playerWindow(pid: pid),
              let button = firstPlayButton(in: window),
              let row = parent(of: button)
        else { return nil }
        let target = Target(pid: pid, button: button, row: row)
        cached = target
        return target
    }

    private func currentPID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.processIdentifier
    }

    private func playerWindow(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        // Chromium 只有在收到辅助功能请求后才会构建网页内容树。
        // 这两个 setter 即使返回 -25208 / -25205 也能触发它，所以不要看返回值。
        _ = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        _ = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement]
        else { return nil }
        // 播放器窗口通常在前面；倒序找，命中的概率更高。
        for window in windows.reversed() {
            if firstPlayButton(in: window) != nil { return window }
        }
        return nil
    }

    private func firstPlayButton(in root: AXUIElement) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var index = 0
        while index < queue.count && index < 12_000 {
            let (element, depth) = queue[index]
            index += 1
            if depth > 30 { continue }
            if string(element, kAXRoleAttribute as String) == kAXButtonRole as String,
               string(element, kAXDescriptionAttribute as String).trimmingCharacters(in: .whitespacesAndNewlines) == "播放/暂停" {
                return element
            }
            for child in children(of: element) {
                queue.append((child, depth + 1))
            }
        }
        return nil
    }

    private func validRow(_ target: Target) -> AXUIElement? {
        guard string(target.button, kAXDescriptionAttribute as String).trimmingCharacters(in: .whitespacesAndNewlines) == "播放/暂停",
              timeTexts(in: target.row).count >= 2
        else { return nil }
        return target.row
    }

    // MARK: - 时间文本

    private func timeTexts(in root: AXUIElement) -> [String] {
        var result: [String] = []
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var index = 0
        while index < queue.count && index < 200 {
            let (element, depth) = queue[index]
            index += 1
            guard depth <= 5 else { continue }
            if string(element, kAXRoleAttribute as String) == kAXStaticTextRole as String {
                let value = string(element, kAXValueAttribute as String).trimmingCharacters(in: .whitespacesAndNewlines)
                if value.range(of: "^[0-9]{1,2}:[0-9]{2}(:[0-9]{2})?$", options: .regularExpression) != nil {
                    result.append(value)
                }
            }
            for child in children(of: element) {
                queue.append((child, depth + 1))
            }
        }
        return result
    }

    static func seconds(_ text: String) -> Double? {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    // MARK: - 辅助功能

    private func ensureAccessibility() -> Bool {
        if AXIsProcessTrusted() { return true }
        if !askedForAccessibility {
            askedForAccessibility = true
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            DebugLog.line("bili accessibility requested")
        }
        return false
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let list = value as? [AXUIElement]
        else { return [] }
        return list
    }

    private func parent(of element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &value) == .success,
              let value
        else { return nil }
        return (value as! AXUIElement)
    }

    private func string(_ element: AXUIElement, _ name: String) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let value
        else { return "" }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

}
