import AppKit
import SwiftUI

/// 取景框拖出岛体后的独立小窗：不在岛进程里另开采集，只复用 CameraService 的帧。
@MainActor
final class CameraPreviewWindowController {
    static let shared = CameraPreviewWindowController()

    private var panel: CameraPreviewPanel?
    private var closeHandler: (() -> Void)?
    private var resizeMonitor: Any?
    private var resizeStartFrame: NSRect?
    private var resizeStartMouse: NSPoint?

    private var tearOffMonitor: Any?
    private var tearOffSourceFrame: NSRect?
    private var tearOffStartMouse: NSPoint?
    private var tearOffStarted = false

    private var windowDragMonitor: Any?
    private var windowDragStartMouse: NSPoint?
    private var windowDragStartOrigin: NSPoint?
    private var windowDragMoved = false
    private var endingWindowDrag = false
    private let snapThreshold: CGFloat = 44

    var isVisible: Bool { panel?.isVisible == true }

    private init() {}

    /// 在岛内预览上按下鼠标时先只装监听，不建窗；越过 3pt 才建一个与预览同位置、同尺寸的浮窗。
    /// 这样窗口出现的第一帧就在手指下面，不会从鼠标中心“跳”出来。
    func armTearOff(from screenFrame: NSRect, at startPoint: NSPoint, onClose: @escaping () -> Void) -> Bool {
        guard tearOffMonitor == nil, panel == nil else { return false }
        tearOffSourceFrame = screenFrame
        tearOffStartMouse = startPoint
        tearOffStarted = false
        closeHandler = onClose
        tearOffMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .leftMouseDragged:
                self.dragTearOff(event)
            case .leftMouseUp:
                self.endTearOff(event)
            default:
                break
            }
            return event
        }
        return true
    }

    private func dragTearOff(_ event: NSEvent) {
        guard let source = tearOffSourceFrame, let start = tearOffStartMouse else { return }
        let mouse = screenLocation(of: event)
        let dx = mouse.x - start.x
        let dy = mouse.y - start.y
        if panel == nil {
            guard (dx * dx + dy * dy).squareRoot() > 3 else { return }
            makeTearOffPanel(at: source)
            tearOffStarted = true
            CameraService.shared.previewTearOffDidBegin()
        }
        panel?.setFrameOrigin(NSPoint(x: source.minX + dx, y: source.minY + dy))
    }

    private func makeTearOffPanel(at frame: NSRect) {
        let panel = CameraPreviewPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // 比岛更高一层，岛展开、菜单栏或其他 App 激活时，取景窗都保持在最上面。
        // 注意 isFloatingPanel 会把 level 重置成 .floating(3)，所以先关掉再把 level 设高。
        panel.isFloatingPanel = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.minSize = NSSize(width: 148, height: 148)
        panel.maxSize = NSSize(width: 720, height: 720)
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: CameraDetachedPreviewView { [weak self] in
            self?.requestClose()
        })
        self.panel = panel
        panel.orderFrontRegardless()
    }

    private func endTearOff(_ event: NSEvent) {
        removeTearOffMonitor()
        guard let panel else {
            // 只是点了一下预览，没有拖动。
            CameraService.shared.finishPreviewTearOff(detached: false)
            return
        }

        let mouse = screenLocation(of: event)
        let outside = !(IslandWindowController.shared?.panelFrame.contains(mouse) ?? false)
        if outside, tearOffStarted {
            panel.ignoresMouseEvents = false
            panel.isMovableByWindowBackground = false
            panel.makeKey()
            clampToScreen(panel)
            CameraService.shared.finishPreviewTearOff(detached: true)
        } else {
            // 没拖出岛：先让岛内预览恢复，再把浮窗动画放回原位。
            CameraService.shared.finishPreviewTearOff(detached: false)
            let source = tearOffSourceFrame ?? panel.frame
            panel.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(source, display: true)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    self?.close()
                }
            })
        }

        tearOffSourceFrame = nil
        tearOffStartMouse = nil
        tearOffStarted = false
    }

    /// 浮窗建立后拖动画面：用本地事件监听直接改窗口 origin，比 isMovableByWindowBackground 跟手。
    func beginWindowDrag(at point: NSPoint) {
        guard let panel, windowDragMonitor == nil else { return }
        windowDragStartMouse = point
        windowDragStartOrigin = panel.frame.origin
        windowDragMoved = false
        CameraService.shared.setPreviewSnapHint(false)
        windowDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseUp {
                self.endWindowDrag()
            } else {
                self.updateWindowDrag(event)
            }
            return event
        }
    }

    private func updateWindowDrag(_ event: NSEvent) {
        guard let panel, let startMouse = windowDragStartMouse, let startOrigin = windowDragStartOrigin else { return }
        let point = screenLocation(of: event)
        if !windowDragMoved {
            let dx = point.x - startMouse.x
            let dy = point.y - startMouse.y
            windowDragMoved = (dx * dx + dy * dy).squareRoot() > 3
        }
        panel.setFrameOrigin(NSPoint(x: startOrigin.x + point.x - startMouse.x, y: startOrigin.y + point.y - startMouse.y))
        if windowDragMoved {
            updateSnapHint(for: panel)
        }
    }

    func endWindowDrag() {
        guard !endingWindowDrag else { return }
        endingWindowDrag = true
        defer { endingWindowDrag = false }

        let wasDragging = windowDragMonitor != nil && windowDragMoved
        let shouldSnap = wasDragging && panel.map { isNearIsland($0.frame) } == true

        if let monitor = windowDragMonitor {
            NSEvent.removeMonitor(monitor)
        }
        windowDragMonitor = nil
        windowDragStartMouse = nil
        windowDragStartOrigin = nil
        windowDragMoved = false
        CameraService.shared.setPreviewSnapHint(false)

        if shouldSnap {
            // 等本次 mouseUp 处理完再关窗，避免在事件回调里移除正在接收事件的窗口。
            DispatchQueue.main.async {
                CameraService.shared.attachPreview()
            }
        }
    }

    private func updateSnapHint(for panel: NSPanel) {
        CameraService.shared.setPreviewSnapHint(isNearIsland(panel.frame))
    }

    private func isNearIsland(_ frame: NSRect) -> Bool {
        guard let island = IslandWindowController.shared else { return false }
        return island.panelFrame.insetBy(dx: -snapThreshold, dy: -snapThreshold).intersects(frame)
    }

    private func screenLocation(of event: NSEvent) -> NSPoint {
        guard let window = event.window else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }

    private func clampToScreen(_ panel: NSPanel) {
        guard let screen = panel.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var frame = panel.frame
        frame.origin.x = min(max(frame.origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
        frame.origin.y = min(max(frame.origin.y, visible.minY), max(visible.minY, visible.maxY - frame.height))
        panel.setFrame(frame, display: true)
    }

    private func removeTearOffMonitor() {
        if let tearOffMonitor {
            NSEvent.removeMonitor(tearOffMonitor)
        }
        tearOffMonitor = nil
    }

    func close() {
        removeTearOffMonitor()
        endWindowDrag()
        closeHandler = nil
        endResize()
        panel?.delegate = nil
        panel?.close()
        panel = nil
        tearOffSourceFrame = nil
        tearOffStartMouse = nil
        tearOffStarted = false
    }

    /// 浮窗右下角的缩放手柄：宽高分别调整，顶部和左侧边缘不动。
    /// 用 AppKit 的本地事件监听而不是 SwiftUI translation：窗口在拖动中会移动，
    /// translation 会随着视图位置变化提前断掉，拖不满一整段。
    func beginResize() {
        guard resizeMonitor == nil, let panel else { return }
        resizeStartFrame = panel.frame
        resizeStartMouse = NSEvent.mouseLocation
        resizeMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseUp {
                self.endResize()
            } else {
                self.updateResize(event)
            }
            return event
        }
    }

    private func updateResize(_ event: NSEvent) {
        guard let panel, let start = resizeStartFrame, let mouse = resizeStartMouse else { return }
        let point = screenLocation(of: event)
        let growX = point.x - mouse.x
        let growY = mouse.y - point.y
        // 窗口按取景帧的宽高比缩放：画面始终等比填满，缩放窗口本身不会再裁一次画面。
        let aspect = liveFrameAspect()
        let delta = abs(growX) >= abs(growY) ? growX : growY * aspect
        var width = min(max(start.width + delta, 148), 720)
        var height = width / aspect
        if height < 148 {
            height = 148
            width = height * aspect
        }
        if height > 720 {
            height = 720
            width = height * aspect
        }
        var frame = start
        frame.origin.x = start.minX
        frame.origin.y = start.maxY - height
        frame.size = NSSize(width: width, height: height)
        panel.setFrame(frame, display: true)
    }

    /// 取景流的宽高比（当前 320×320 方形）；没有帧时按 1:1。
    private func liveFrameAspect() -> CGFloat {
        guard let size = CameraService.shared.frame?.size, size.width > 0, size.height > 0 else { return 1 }
        return min(2.6, max(0.4, size.width / size.height))
    }

    func endResize() {
        if let monitor = resizeMonitor {
            NSEvent.removeMonitor(monitor)
        }
        resizeMonitor = nil
        resizeStartFrame = nil
        resizeStartMouse = nil
    }

    private func requestClose() {
        let handler = closeHandler
        close()
        handler?()
    }
}

/// 无标题栏浮窗，但仍可成为 key window，方便点关闭按钮和拖缩放手柄。
private final class CameraPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 浮窗内容：画面按 1:1 居中，多余空间留黑；关闭按钮回收到岛内。
struct CameraDetachedPreviewView: View {
    @ObservedObject private var camera = CameraService.shared
    var onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                Color.black
                CameraPreviewSurface(
                    width: max(1, geo.size.width),
                    height: max(1, geo.size.height),
                    allowsDetach: false
                )

                if !camera.previewTearingOff {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.82))
                            .frame(width: 22, height: 22)
                            .background(Color.black.opacity(0.52), in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .padding(9)
                    .help("收回岛内")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .overlay(alignment: .bottomTrailing) {
                if !camera.previewTearingOff {
                    resizeGrip
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .background(Color.clear)
        .animation(.easeOut(duration: 0.12), value: camera.previewTearingOff)
    }

    private var resizeGrip: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(.white.opacity(0.55))
            .frame(width: 24, height: 24)
            .background(Color.black.opacity(0.52), in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { _ in
                        CameraPreviewWindowController.shared.beginResize()
                    }
                    .onEnded { _ in
                        CameraPreviewWindowController.shared.endResize()
                    }
            )
            .padding(10)
            .help("拖动缩放")
    }
}
