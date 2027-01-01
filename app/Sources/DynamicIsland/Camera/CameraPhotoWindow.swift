import AppKit
import SwiftUI

extension NSPasteboard.PasteboardType {
    /// 只用于识别「从岛内相机缩略图拖出」的文件拖拽，避免落到岛上时误触发隔空投送。
    static let cameraPhotoThumbnail = NSPasteboard.PasteboardType("local.dsh.dynamicisland.camera-photo-thumbnail")
}

/// 相机缩略图的文件拖拽与独立照片窗。
/// 拖进聊天框 / 其他应用时是标准文件拖拽；目标不接受文件时可在松手处留下独立照片窗。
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
    private var thumbnailSourceView: NSView?
    private var fileDragSource: CameraPhotoDragSource?
    private var fileDragImage: NSImage?
    private var fileDragStartOffset = CGSize.zero

    /// 文件拖拽期间让岛保持展开，松手后再恢复正常的悬停收起。
    private(set) var isDraggingFile = false

    var isVisible: Bool { panel?.isVisible == true }

    private init() {}

    // MARK: - 缩略图拖出

    /// 在缩略图上按下时只装监听：岛内拖动先移动缩略图，越过 3pt 拖动阈值后继续处理；
    /// 出岛时切成系统文件拖拽并让岛保持展开，避免视图被收起打断。
    func beginThumbnailDrag(
        shot: URL,
        image: NSImage,
        container: CGSize,
        size: CGFloat,
        at point: NSPoint,
        sourceView: NSView
    ) {
        removeThumbnailMonitor()
        thumbnailShot = shot
        thumbnailImage = image
        thumbnailContainer = container
        thumbnailSize = size
        thumbnailStartMouse = point
        thumbnailStartOffset = CameraPanelState.shared.thumbnailOffset
        thumbnailMoved = false
        thumbnailSourceView = sourceView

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
            let proposed = CGSize(
                width: thumbnailStartOffset.width + dx,
                height: thumbnailStartOffset.height + dy
            )
            let clamped = CameraThumbnailButton.clamp(
                proposed,
                container: thumbnailContainer,
                size: thumbnailSize
            )
            CameraPanelState.shared.thumbnailOffset = clamped
        } else {
            beginFileDrag(from: event)
        }
    }

    /// 越过岛体边界后切成系统文件拖拽：对话框能收到 fileURL / 图片数据，
    /// 目标不支持文件时会话结束后仍在松手位置留出独立照片窗。
    private func beginFileDrag(from event: NSEvent) {
        guard let shot = thumbnailShot,
              let image = thumbnailImage,
              let sourceView = thumbnailSourceView else {
            resetThumbnailGesture()
            return
        }
        removeThumbnailMonitor()
        closePhoto()
        CameraPanelState.shared.thumbnailOffset = thumbnailStartOffset

        fileDragImage = image
        fileDragStartOffset = thumbnailStartOffset
        let source = CameraPhotoDragSource()
        source.onEnded = { [weak self] screenPoint, operation in
            self?.finishFileDrag(at: screenPoint, operation: operation)
        }
        fileDragSource = source
        isDraggingFile = true

        let point = sourceView.convert(event.locationInWindow, from: nil)
        let item = CameraPhotoDragging.draggingItem(shot: shot, image: image, at: point)
        resetThumbnailGesture()
        let session = sourceView.beginDraggingSession(with: [item], event: event, source: source)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    private func finishFileDrag(at screenPoint: NSPoint, operation: NSDragOperation) {
        isDraggingFile = false
        fileDragSource = nil
        let image = fileDragImage
        let startOffset = fileDragStartOffset
        fileDragImage = nil
        fileDragStartOffset = .zero
        CameraPanelState.shared.thumbnailOffset = startOffset
        DebugLog.line("camera photo drag ended op=\(operation.rawValue)")

        // 目标接受了文件（聊天输入框、Finder 等）就到此为止；
        // 拖回岛内或目标不收时，在岛外松手位置保留原来的独立照片窗手感。
        guard operation.isEmpty, let image, !cameraDropContains(screenPoint) else { return }
        showFloatingPhoto(image: image, at: screenPoint)
    }

    private func endThumbnailDrag(_ event: NSEvent) {
        removeThumbnailMonitor()

        let point = screenLocation(of: event)
        let moved = thumbnailMoved
        let droppedInside = cameraDropContains(point)
        let shot = thumbnailShot
        let image = thumbnailImage
        let finalOffset = CameraPanelState.shared.thumbnailOffset
        let startOffset = thumbnailStartOffset

        resetThumbnailGesture()

        guard moved else {
            // 没拖动，保持原来的单击打开原图行为。
            if let shot {
                NSWorkspace.shared.open(shot)
            }
            return
        }

        if droppedInside {
            CameraPanelState.shared.thumbnailOffset = finalOffset
        } else {
            CameraPanelState.shared.thumbnailOffset = startOffset
            if let image {
                showFloatingPhoto(image: image, at: point)
            }
        }
    }

    private func resetThumbnailGesture() {
        thumbnailStartMouse = nil
        thumbnailShot = nil
        thumbnailImage = nil
        thumbnailContainer = .zero
        thumbnailSize = 0
        thumbnailMoved = false
        thumbnailSourceView = nil
        CameraPanelState.shared.draggingThumbnail = false
    }

    private func removeThumbnailMonitor() {
        if let monitor = thumbnailMonitor {
            NSEvent.removeMonitor(monitor)
        }
        thumbnailMonitor = nil
    }

    // MARK: - 照片窗

    private func showFloatingPhoto(image: NSImage, at point: NSPoint) {
        makePhotoPanel(image: image, at: point)
        guard let panel else { return }
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()
        panel.makeKey()
        clampPhotoToScreen()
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

/// 文件拖拽源：给聊天输入框 / 其他应用提供真实文件 URL 与图片数据，并负责收尾。
@MainActor
private final class CameraPhotoDragSource: NSObject, NSDraggingSource {
    var onEnded: ((NSPoint, NSDragOperation) -> Void)?

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
        true
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onEnded?(screenPoint, operation)
        onEnded = nil
    }
}

/// 组装系统拖拽需要的 pasteboard 和缩略图拖影。
@MainActor
private enum CameraPhotoDragging {
    static let dragSide: CGFloat = 76

    static func draggingItem(shot: URL, image: NSImage, at point: NSPoint) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: pasteboardItem(shot: shot, image: image))
        let frame = NSRect(
            x: point.x - dragSide / 2,
            y: point.y - dragSide / 2,
            width: dragSide,
            height: dragSide
        )
        item.setDraggingFrame(frame, contents: previewImage(from: image))
        return item
    }

    static func pasteboardItem(shot: URL, image: NSImage) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(shot.absoluteString, forType: .fileURL)
        item.setData(Data("1".utf8), forType: .cameraPhotoThumbnail)
        if let tiff = image.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
            if let bitmap = NSBitmapImageRep(data: tiff),
               let png = bitmap.representation(using: .png, properties: [:]) {
                item.setData(png, forType: .png)
            }
        }
        return item
    }

    static func previewImage(from image: NSImage) -> NSImage {
        let side = dragSide
        let canvas = NSImage(size: NSSize(width: side, height: side))
        canvas.lockFocus()
        defer { canvas.unlockFocus() }

        let rect = NSRect(x: 4, y: 4, width: side - 8, height: side - 8)
        let path = NSBezierPath(roundedRect: rect, xRadius: 13, yRadius: 13)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.black.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        let source = image.size
        if source.width > 0, source.height > 0 {
            let scale = max(rect.width / source.width, rect.height / source.height)
            let drawSize = NSSize(width: source.width * scale, height: source.height * scale)
            let drawRect = NSRect(
                x: rect.midX - drawSize.width / 2,
                y: rect.midY - drawSize.height / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            image.draw(
                in: drawRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.62).setStroke()
        path.lineWidth = 1
        path.stroke()
        return canvas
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
                at: point,
                sourceView: view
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
                at: point,
                sourceView: view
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
