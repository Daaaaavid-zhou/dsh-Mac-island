import Darwin
import Foundation

/// 设置页「一键锁屏」：先请求系统立即锁定，再让显示器休眠。
///
/// macOS 26 移除了旧版 `CGSession -suspend` 可执行文件；`login.framework` 的
/// `SACLockScreenImmediate` 在进程内仍可解析并触发锁屏。这里通过 `dlsym`
/// 惰性解析，符号不可用时降级为 `pmset displaysleepnow`，不会在启动时崩溃。
enum LockScreenAction {
    private typealias LockFunction = @convention(c) () -> Void

    private static let loginFrameworkPath =
        "/System/Library/PrivateFrameworks/login.framework/Versions/A/login"

    /// 持有已打开的 handle，避免重复点击时反复加载框架。
    private static let systemLock: LockFunction? = {
        guard let handle = dlopen(loginFrameworkPath, RTLD_LAZY | RTLD_LOCAL) else {
            DebugLog.line("lock screen: login.framework unavailable")
            return nil
        }
        guard let symbol = dlsym(handle, "SACLockScreenImmediate") else {
            DebugLog.line("lock screen: SACLockScreenImmediate not found")
            return nil
        }
        return unsafeBitCast(symbol, to: LockFunction.self)
    }()

    static var canLockImmediately: Bool { systemLock != nil }

    /// 立即锁定屏幕并让显示器休眠。返回是否成功发出了系统级锁屏请求。
    @discardableResult
    static func perform() -> Bool {
        let invoked = systemLock != nil
        if let systemLock {
            systemLock()
            DebugLog.line("lock screen: SACLockScreenImmediate requested")
        } else {
            DebugLog.line("lock screen: immediate lock unavailable, falling back to display sleep")
        }
        sleepDisplay()
        return invoked
    }

    private static func sleepDisplay() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            DebugLog.line("lock screen: pmset displaysleepnow failed: \(error.localizedDescription)")
        }
    }
}
