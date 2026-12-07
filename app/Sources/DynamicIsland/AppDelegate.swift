import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var island: IslandWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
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
        CameraService.shared.shutdown()
    }
}
