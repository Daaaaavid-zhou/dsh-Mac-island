import AppKit

/// 从岛上跳到 DSH：DSH 桌面端只注册了 dsh://open 这一个深链，
/// 它会聚焦主窗口，不会新建窗口或会话。
enum HarnessLink {
    static let bundleID = "com.deepseek.dsh"

    static func focus() {
        if let url = URL(string: "dsh://open") {
            NSWorkspace.shared.open(url)
        }
        // dsh://open 已经会聚焦；这里再激活一次，避免 URL 被系统吞掉时没反应。
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate(
            options: [.activateIgnoringOtherApps, .activateAllWindows]
        )
    }
}
