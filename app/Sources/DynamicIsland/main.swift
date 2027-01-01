import AppKit

// 顶层代码不自动进入主 actor，这里显式声明后即可直接调用 @MainActor 类型。
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    // NSApplication.delegate is weak. Keep the launch delegate alive for the
    // entire run loop; otherwise optimized builds may release it before run().
    withExtendedLifetime(delegate) {
        app.run()
    }
}
