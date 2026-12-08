import AppKit
import SwiftUI

/// 从左下角缩略图拖出的独立照片窗。
/// 只跟照片文件走，不依赖 CameraService 的取景流：岛收起、取景停止后照片仍然保留。
@MainActor
final class CameraPhotoWindowController {
    static let shared = CameraPhotoWindowController()

    private var panel: CameraPhotoPanel?
    private var photoGrabOffset: NSPoint?

    private var thumbnailMonitor: Any?
    private var thumbnailStartMouse: NSPoint?
    private var thumbnailStartOffset = CGSize.zero
    private var thumbnailContainer: CGSize = .zero
    private var thumbnailSize: CGFloat = 0
    private var thumbnailShot: URL?
    private var thumbnailImage: NSImage?
    private var thumbnailMoved = false
    private var thumbnailLeftIsland = false
    private var thumbnailEverLeft = false
    private var thumbnailDropOffset = CGSize.zero

    var isVisible: Bool { panel?.isVisible == true }

    private init() {}

    // MARK: - 缩略图拖出

    /// 在缩略图上按下时只装监听。越过 3pt 后，拖出岛体才创建照片窗；
    /// 这样岛因为鼠标离开而收起时，拖动仍由本地事件监听接手，不会被 SwiftUI 视图销毁打断。
    func beginThumbnailDrag(
        shot: URL,
        image: NSImage,
        container: CGSize,
        size: CGFloat,
        at point: NSPoint
    ) {
        removeThumbnailMonitor()
        thumbnailShot = shot
        thumbnailImage = image
        thumbnailContainer = container
        thumbnailSize = size
        thumbnailStartMouse = point
        thumbnailStartOffset = CameraPanelState.shared.thumbnailOffset
        thumbnailMoved = false
        thumbnailLeftIsland = false
        thumbnailEverLeft = false
        thumbnailDropOffset = thumbnailStartOffset

        thumbnailMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .leftMouseDragged:
                self.dragThumbnail(event)
                return nil
            case .leftMouseUp:
                self.endThumbnailDrag(event)
                return nil
            default:
                return event
            }
        }
    }

    private func dragThumbnail(_ event: NSEvent) {
        guard let start = thumbnailStartMouse else { return }
        let point = screenLocation(of: event)
        let dx = point.x - start.x
        let dy = point.y - start.y

        if !thumbnailMoved {
            guard (dx * dx + dy * dy).squareRoot() >= 3 else { return }
            thumbnailMoved = true
            CameraPanelState.shared.draggingThumbnail = true
        }

        if cameraDropContains(point) {
            if thumbnailLeftIsland {
                thumbnailLeftIsland = false
                closePhoto()
            }
            let proposed = CGSize(
                width: thumbnailStartOffset.width + dx,
                height: thumbnailStartOffset.height + dy
            )
            let clamped = CameraThumbnailButton.clamp(
                proposed,
                container: thumbnailContainer,
                size: thumbnailSize
            )
            thumbnailDropOffset = clamped
            CameraPanelState.shared.thumbnailOffset = clamped
        } else {
            if !thumbnailLeftIsland {
                thumbnailLeftIsland = true
                thumbnailEverLeft = true
                // 照片拖出后，岛里的缩略图留在原位，不跟着跑。
                CameraPanelState.shared.thumbnailOffset = thumbnailStartOffset
            }
            ensurePhoto(at: point)
            updatePhotoPosition(at: point)
        }
    }

    private func endThumbnailDrag(_ event: NSEvent) {
        removeThumbnailMonitor()

        let point = screenLocation(of: event)
        let moved = thumbnailMoved
        let everLeft = thumbnailEverLeft
        let droppedInside = cameraDropContains(point)
        let shot = thumbnailShot
        let finalOffset = thumbnailDropOffset
        let startOffset = thumbnailStartOffset

        thumbnailStartMouse = nil
        thumbnailShot = nil
        thumbnailImage = nil
        thumbnailContainer = .zero
        thumbnailSize = 0
        thumbnailMoved = false
        thumbnailLeftIsland = false
        thumbnailEverLeft = false
        thumbnailDropOffset = .zero
        CameraPanelState.shared.draggingThumbnail = false

        guard moved else {
            // 没拖动，保持原来的单击打开原图行为。
            if let shot {
                NSWorkspace.shared.open(shot)
            }
            return
        }

        if droppedInside || !everLeft {
            closePhoto()
            CameraPanelState.shared.thumbnailOffset = everLeft ? startOffset : finalOffset
        } else {
            CameraPanelState.shared.thumbnailOffset = startOffset
            panel?.ignoresMouseEvents = false
            panel?.orderFrontRegardless()
            panel?.makeKey()
            clampPhotoToScreen()
        }
    }

    private func removeThumbnailMonitor() {
        if let monitor = thumbnailMonitor {
            NSEvent.removeMonitor(monitor)
        }
        thumbnailMonitor = nil
    }

    // MARK: - 照片窗

    private func ensurePhoto(at point: NSPoint) {
        guard let image = thumbnailImage else { return }
        if panel == nil {
            makePhotoPanel(image: image, at: point)
        }
    }

    private func makePhotoPanel(image: NSImage, at point: NSPoint) {
        closePhoto()

        let size = Self.windowSize(for: image)
        let offset = NSPoint(x: size.width / 2, y: size.height / 2)
        photoGrabOffset = offset

        let panel = CameraPhotoPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.contentView = CameraPhotoContentView(
            frame: NSRect(origin: .zero, size: size),
            image: image
        ) { [weak self] in
            self?.closePhoto()
        }
        self.panel = panel
        panel.setFrameOrigin(clampedOrigin(
            NSPoint(x: point.x - offset.x, y: point.y - offset.y),
            size: size
        ))
        panel.orderFrontRegardless()
    }

    private func updatePhotoPosition(at point: NSPoint) {
        guard let panel, let grab = photoGrabOffset else { return }
        let origin = NSPoint(x: point.x - grab.x, y: point.y - grab.y)
        panel.setFrameOrigin(clampedOrigin(origin, size: panel.frame.size))
    }

    private func clampPhotoToScreen() {
        guard let panel else { return }
        panel.setFrameOrigin(clampedOrigin(panel.frame.origin, size: panel.frame.size))
    }

    private func clampedOrigin(_ origin: NSPoint, size: NSSize) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return origin }
        let area = visible.insetBy(dx: 8, dy: 8)
        return NSPoint(
            x: min(max(origin.x, area.minX), max(area.minX, area.maxX - size.width)),
            y: min(max(origin.y, area.minY), max(area.minY, area.maxY - size.height))
        )
    }

    func closePhoto() {
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        photoGrabOffset = nil
    }

    // MARK: - 几何

    /// 照片窗长边最大 300pt，短边至少 120pt；比例不合适的照片在窗内留黑边。
    private static func windowSize(for image: NSImage) -> NSSize {
        let source = image.size
        guard source.width > 0, source.height > 0 else {
            return NSSize(width: 220, height: 220)
        }
        let longest = max(source.width, source.height)
        let scale = min(1, 300 / longest)
        return NSSize(
            width: max(120, source.width * scale),
            height: max(120, source.height * scale)
        )
    }

    private func cameraDropContains(_ point: NSPoint) -> Bool {
        guard let island = IslandWindowController.shared else { return false }
        return island.isCameraPanelVisible && island.panelFrame.contains(point)
    }

    private func screenLocation(of event: NSEvent) -> NSPoint {
        guard let window = event.window else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }
}

/// 缩略图上的透明接收层。鼠标按下后把后续拖动交给 CameraPhotoWindowController 的本地监听，
/// 即使岛收起、缩略图视图消失，拖动也不会断。
@MainActor
struct CameraThumbnailInteractionView: NSViewRepresentable {
    let shot: URL
    let image: NSImage
    let container: CGSize
    let size: CGFloat

    func makeNSView(context: Context) -> CameraThumbnailHitView {
        let view = CameraThumbnailHitView()
        view.onPress = { [shot, image, container, size] point in
            CameraPhotoWindowController.shared.beginThumbnailDrag(
                shot: shot,
                image: image,
                container: container,
                size: size,
                at: point
            )
        }
        return view
    }

    func updateNSView(_ view: CameraThumbnailHitView, context: Context) {
        view.onPress = { [shot, image, container, size] point in
            CameraPhotoWindowController.shared.beginThumbnailDrag(
                shot: shot,
                image: image,
                container: container,
                size: size,
                at: point
            )
        }
    }
}

final class CameraThumbnailHitView: NSView {
    var onPress: ((NSPoint) -> Void)?

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        onPress?(point)
    }
}

// MARK: - 照片窗视图

private final class CameraPhotoPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class CameraPhotoContentView: NSView {
    private let image: NSImage
    private let closeButton = NSButton()
    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?
    private let onClose: () -> Void

    init(frame: NSRect, image: NSImage, onClose: @escaping () -> Void) {
        self.image = image
        self.onClose = onClose
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = 20
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor

        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.imagePosition = .imageOnly
        closeButton.imageScaling = .scaleProportionallyDown
        if let symbol = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭") {
            closeButton.image = symbol
            closeButton.contentTintColor = .white
        }
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = "关闭"
        closeButton.wantsLayer = true
        closeButton.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.52).cgColor
        closeButton.layer?.cornerRadius = 11
        closeButton.layer?.borderWidth = 0.5
        closeButton.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        addSubview(closeButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func layout() {
        super.layout()
        closeButton.frame = NSRect(
            x: bounds.width - 31,
            y: bounds.height - 31,
            width: 22,
            height: 22
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()

        let source = image.size
        guard source.width > 0, source.height > 0 else { return }
        let scale = min(bounds.width / source.width, bounds.height / source.height)
        let drawSize = NSSize(width: source.width * scale, height: source.height * scale)
        let rect = NSRect(
            x: (bounds.width - drawSize.width) / 2,
            y: (bounds.height - drawSize.height) / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: rect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }

    override func mouseDown(with event: NSEvent) {
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window?.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let startMouse = dragStartMouse, let startOrigin = dragStartOrigin else { return }
        let point = NSEvent.mouseLocation
        var origin = NSPoint(
            x: startOrigin.x + point.x - startMouse.x,
            y: startOrigin.y + point.y - startMouse.y
        )
        if let screen = window.screen ?? NSScreen.main {
            let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            origin.x = min(max(origin.x, area.minX), max(area.minX, area.maxX - window.frame.width))
            origin.y = min(max(origin.y, area.minY), max(area.minY, area.maxY - window.frame.height))
        }
        window.setFrameOrigin(origin)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartMouse = nil
        dragStartOrigin = nil
    }

    @objc private func closeTapped() {
        onClose()
    }
}
