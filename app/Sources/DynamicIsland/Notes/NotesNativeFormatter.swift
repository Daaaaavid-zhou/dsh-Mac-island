import AppKit
import ApplicationServices
import Foundation

/// AppleScript 能把文字写入备忘录，却不能指定“标题”和“核对清单”这两种原生段落样式。
/// 写入后短暂激活备忘录，用辅助功能选中对应段落套用原生样式，再把焦点还给原来的应用。
enum NotesNativeFormatter {
    private enum AXAttr {
        static let role = kAXRoleAttribute as String
        static let title = kAXTitleAttribute as String
        static let value = kAXValueAttribute as String
        static let children = kAXChildrenAttribute as String
        static let actions = "AXActions"
        static let focused = kAXFocusedAttribute as String
        static let selectedRange = kAXSelectedTextRangeAttribute as String
        static let menuBar = "AXMenuBar"
        static let makeTodo = "ICMacTextViewAccessibilityActionMakeTodo"
        static let markCompleted = "ICMacTextViewAccessibilityActionMarkAsCompleted"
        static let markIncomplete = "ICMacTextViewAccessibilityActionMarkAsIncomplete"
    }

    enum Failure: Error { case notesNotRunning, textNotVisible, titleStyle, missingChecklistAction, missingCompletionAction }

    static func format(title: String, itemTexts: [String], completed: [Bool]) -> Result<Void, NotesBridgeError> {
        guard let notes = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Notes").first else {
            return .failure(.script("无法连接系统备忘录"))
        }
        let previous = NSWorkspace.shared.frontmostApplication
        let needsActivation = previous?.processIdentifier != notes.processIdentifier
        if needsActivation { _ = notes.activate(options: [.activateAllWindows]) }
        defer {
            if needsActivation, let previous, !previous.isTerminated {
                _ = previous.activate(options: [.activateAllWindows])
            }
        }
        for _ in 0..<25 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == notes.processIdentifier { break }
            Thread.sleep(forTimeInterval: 0.04)
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == notes.processIdentifier else {
            return .failure(.script("无法切换到系统备忘录"))
        }

        let app = AXUIElementCreateApplication(notes.processIdentifier)
        let expected = ([title] + itemTexts).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var textArea: AXUIElement?
        var plain = ""
        for _ in 0..<30 {
            if let area = findTextArea(in: app, matching: expected), let value = attribute(area, AXAttr.value) as? String {
                textArea = area
                plain = value
                break
            }
            Thread.sleep(forTimeInterval: 0.045)
        }
        guard let area = textArea else { return .failure(.script("无法定位刚写入的备忘录")) }
        _ = setAttribute(area, AXAttr.focused, kCFBooleanTrue)

        let ns = plain as NSString
        let full = ns.range(of: expected)
        guard full.location != NSNotFound else {
            return .failure(.script("无法定位备忘录标题"))
        }
        let base = full.location
        let titleRange = NSRange(location: base, length: min((title as NSString).length, ns.length - base))
        guard select(area, range: titleRange), let heading = findMenuItem(in: app, title: "标题"),
              AXUIElementPerformAction(heading, kAXPressAction as CFString) == .success else {
            return .failure(.script("无法将首行设为原生标题"))
        }
        Thread.sleep(forTimeInterval: 0.09)

        guard let refreshed = findTextArea(in: app, matching: expected),
              let refreshedValue = attribute(refreshed, AXAttr.value) as? String else {
            return .failure(.script("设置标题后找不到备忘录正文"))
        }
        let freshNS = refreshedValue as NSString
        let located = freshNS.range(of: expected)
        guard located.location != NSNotFound else {
            return .failure(.script("设置标题后无法定位事项段落"))
        }
        let start = located.location
        let itemsStart = start + min((title as NSString).length + 1, freshNS.length)
        guard !itemTexts.isEmpty else { return .success(()) }
        let itemsLength = max(0, freshNS.length - itemsStart)
        guard select(refreshed, range: NSRange(location: itemsStart, length: itemsLength)) else {
            return .failure(.script("无法选中事项段落"))
        }
        _ = AXUIElementPerformAction(refreshed, AXAttr.makeTodo as CFString)
        Thread.sleep(forTimeInterval: 0.14)

        // Apple 的私有动作成功时也可能返回失败码，因此以动作列表变化为准。
        guard let checklist = findTextArea(in: app, matching: expected),
              let checklistValue = attribute(checklist, AXAttr.value) as? String,
              availableActions(checklist).contains(AXAttr.markCompleted) else {
            return .failure(.script("无法生成原生核对清单"))
        }
        let checklistNS = checklistValue as NSString
        let checklistRange = checklistNS.range(of: expected)
        guard checklistRange.location != NSNotFound else {
            return .failure(.script("生成清单后无法定位事项段落"))
        }
        let itemsBase = checklistRange.location + (title as NSString).length + 1
        var offset = itemsBase
        for (index, text) in itemTexts.enumerated() {
            let length = (text as NSString).length
            defer { offset += length + 1 }
            guard index < completed.count else { continue }
            let wantedCompleted = completed[index]
            guard wantedCompleted else { continue }
            guard offset < checklistNS.length, select(checklist, range: NSRange(location: offset, length: 0)) else {
                return .failure(.script("无法选中待勾选事项"))
            }
            _ = AXUIElementPerformAction(checklist, AXAttr.markCompleted as CFString)
            Thread.sleep(forTimeInterval: 0.055)
        }
        return .success(())
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }

    private static func setAttribute(_ element: AXUIElement, _ key: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, key as CFString, value) == .success
    }

    private static func select(_ area: AXUIElement, range: NSRange) -> Bool {
        var cf = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cf) else { return false }
        return AXUIElementSetAttributeValue(area, AXAttr.selectedRange as CFString, value) == .success
    }

    private static func availableActions(_ element: AXUIElement) -> [String] {
        var actions: CFArray?
        AXUIElementCopyActionNames(element, &actions)
        return (actions as? [String]) ?? []
    }

    private static func findTextArea(in app: AXUIElement, matching expected: String) -> AXUIElement? {
        guard let rootChildren = attribute(app, AXAttr.children) as? [AXUIElement] else { return nil }
        var matches: [AXUIElement] = []
        for child in rootChildren { collectTextAreas(child, into: &matches, depth: 0) }
        let normalized = expected.trimmingCharacters(in: .whitespacesAndNewlines)
        return matches.first { area in
            guard let value = attribute(area, AXAttr.value) as? String else { return false }
            return value.trimmingCharacters(in: .whitespacesAndNewlines) == normalized
        } ?? matches.first { area in
            guard let value = attribute(area, AXAttr.value) as? String else { return false }
            return value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(normalized)
        }
    }

    private static func collectTextAreas(_ element: AXUIElement, into output: inout [AXUIElement], depth: Int) {
        guard depth < 22 else { return }
        if let role = attribute(element, AXAttr.role) as? String, role == "AXTextArea" {
            output.append(element)
        }
        if let children = attribute(element, AXAttr.children) as? [AXUIElement] {
            for child in children { collectTextAreas(child, into: &output, depth: depth + 1) }
        }
    }

    private static func findMenuItem(in app: AXUIElement, title: String) -> AXUIElement? {
        guard let raw = attribute(app, AXAttr.menuBar) else { return nil }
        let menuBar = unsafeBitCast(raw, to: AXUIElement.self)
        return findMenuItem(in: menuBar, title: title, depth: 0)
    }

    private static func findMenuItem(in element: AXUIElement, title: String, depth: Int) -> AXUIElement? {
        guard depth < 10 else { return nil }
        if let role = attribute(element, AXAttr.role) as? String, role == "AXMenuItem",
           let value = attribute(element, AXAttr.title) as? String, value == title {
            return element
        }
        guard let children = attribute(element, AXAttr.children) as? [AXUIElement] else { return nil }
        for child in children {
            if let found = findMenuItem(in: child, title: title, depth: depth + 1) { return found }
        }
        return nil
    }
}
