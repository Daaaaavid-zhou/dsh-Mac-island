import AppKit
import ApplicationServices
import CoreGraphics

/// 哔哩哔哩桌面端的控制桥。
///
/// B站是 Electron 应用，播放器里的播放/暂停按钮和时间文本会暴露在辅助功能树里，
/// 所以暂停可以直接 AXPress；进度条没有对应的 AX 控件，只能把窗口带到前台后
/// 在控制层顶部按比例点一下。MediaRemote 在这台机器上读不到 B站，也不能 seek。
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
        let overlay: AXUIElement
    }

    private var cached: Target?
    private var askedForAccessibility = false

    private init() {}

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
    }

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
        guard let target = locate() else { return false }
        let result = AXUIElementPerformAction(target.button, kAXPressAction as CFString)
        return result == .success
    }

    /// 跳到指定秒数。B站的进度条没有 AX 控件，必须激活窗口后用鼠标点。
    @discardableResult
    func seek(to seconds: Double) -> Bool {
        guard let target = locate(), let snapshot = snapshot(), snapshot.duration > 0 else { return false }
        let overlay = frame(of: target.overlay)
        guard overlay.width > 100, overlay.height > 10 else { return false }
        let ratio = min(max(seconds / snapshot.duration, 0), 1)
        let point = CGPoint(x: overlay.minX + overlay.width * CGFloat(ratio), y: overlay.minY + 5)

        let previous = NSWorkspace.shared.frontmostApplication
        guard let app = NSRunningApplication(processIdentifier: target.pid) else { return false }
        _ = app.activate(options: [.activateAllWindows])
        usleep(350_000)
        // 激活失败时绝不能点，否则坐标会落到当前前台应用上。
        guard app.isActive else {
            previous?.activate(options: [.activateAllWindows])
            return false
        }

        // 先移动鼠标，让播放器把底部控制层显出来，再点进度条。
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(450_000)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(70_000)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp,
                mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)

        // 点完把焦点还给原来的应用，避免 island 点一次进度条就抢走前台。
        if let previous, previous.processIdentifier != target.pid {
            usleep(120_000)
            previous.activate(options: [.activateAllWindows])
        }
        DebugLog.line("bili seek seconds=\(Int(seconds)) ratio=\(String(format: "%.2f", ratio))")
        return true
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
              let row = parent(of: button),
              let overlay = parent(of: row)
        else { return nil }
        let target = Target(pid: pid, button: button, row: row, overlay: overlay)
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
        return windows.first
    }

    private func firstPlayButton(in root: AXUIElement) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var index = 0
        while index < queue.count && index < 12_000 {
            let (element, depth) = queue[index]
            index += 1
            if depth > 30 { continue }
            if string(element, kAXRoleAttribute as String) == kAXButtonRole as String,
               string(element, kAXDescriptionAttribute as String).contains("播放") {
                return element
            }
            for child in children(of: element) {
                queue.append((child, depth + 1))
            }
        }
        return nil
    }

    private func validRow(_ target: Target) -> AXUIElement? {
        guard string(target.button, kAXDescriptionAttribute as String).contains("播放") else { return nil }
        let overlay = frame(of: target.overlay)
        guard overlay.width > 100, overlay.height > 10 else { return nil }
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

    private func frame(of element: AXUIElement) -> CGRect {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        var point = CGPoint.zero
        var size = CGSize.zero
        if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
           let value = positionValue {
            AXValueGetValue(value as! AXValue, .cgPoint, &point)
        }
        if AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
           let value = sizeValue {
            AXValueGetValue(value as! AXValue, .cgSize, &size)
        }
        return CGRect(origin: point, size: size)
    }
}
