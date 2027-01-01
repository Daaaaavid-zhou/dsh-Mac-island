import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var island: IslandWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !IslandFlags.allowMultipleInstances {
            let others = NSRunningApplication.runningApplications(
                withBundleIdentifier: Bundle.main.bundleIdentifier ?? "local.dsh.dynamicisland"
            ).filter { $0.processIdentifier != getpid() && !$0.isTerminated }
            if let existing = others.first {
                existing.activate(options: [.activateAllWindows])
                NSApp.terminate(nil)
                return
            }
        }
        CameraService.shared.reclaimOrphanedStream()
        PowerService.shared.start()
        VPNService.shared.start()
        let controller = IslandWindowController()
        controller.show()
        PowerService.shared.onChargeTargetReached = { [weak controller] level in
            controller?.showChargeNotice(level: level)
        }
        island = controller
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 统一收口：先停可见界面依赖的刷新，再停系统监听和子进程，避免退出过程中继续回调。
        NotesService.shared.deactivate()
        SystemNotificationService.shared.stop()
        AudioActivity.shared.stop()
        WeatherService.shared.stop()
        HarnessService.shared.stop()
        PowerService.shared.stop()
        CameraService.shared.shutdown()
    }
}
