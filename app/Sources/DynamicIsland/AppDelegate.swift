import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var island: IslandWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        PowerService.shared.start()
        VPNService.shared.start()
        let controller = IslandWindowController()
        controller.show()
        island = controller
    }
}
