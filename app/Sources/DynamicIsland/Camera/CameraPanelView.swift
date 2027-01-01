import AppKit
import Darwin
import SwiftUI

/// 展开态相机面板：取景框可拖出岛体，快门、最近照片和归档入口留在右侧。
struct CameraPanelView: View {
    @ObservedObject private var camera = CameraService.shared
    @ObservedObject private var flashState = CameraFlashState.shared

    var body: some View {
        HStack(spacing: 14) {
            previewSlot
            controls
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .animation(.easeInOut(duration: 0.22), value: camera.previewDetached)
        .animation(.easeInOut(duration: 0.22), value: camera.previewTearingOff)
        .animation(.easeOut(duration: 0.14), value: camera.snapHintVisible)
        .onAppear { camera.start() }
        .onDisappear {
            // 浮窗还在时岛可以正常收起；取景流留着给浮窗用。
            if !camera.previewDetached && !camera.previewTearingOff {
                camera.stop()
            }
        }
    }

    /// 取景框开始拖出就撤掉内嵌画面，让右侧控件顺势滑到整行；
    /// 拖回靠近岛时，同一个位置换成灰色吸附框。
    @ViewBuilder
    private var previewSlot: some View {
        if !camera.previewDetached && !camera.previewTearingOff {
            CameraPreviewSurface(side: 148, allowsDetach: true)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else if camera.snapHintVisible {
            dropTarget
                .transition(.opacity)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                title
                Spacer(minLength: 0)
                if camera.lastShot != nil {
                    copyButton
                }
                if camera.previewDetached || camera.previewTearingOff {
                    reattachButton
                }
            }

            if camera.previewDetached || camera.previewTearingOff {
                Text("取景窗已拖出")
                    .islandFont(size: 10.5)
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 5)
            }

            Spacer(minLength: 8)

            HStack {
                Spacer(minLength: 0)
                shutter
                Spacer(minLength: 0)
            }

            Spacer(minLength: 8)

            HStack(spacing: 7) {
                actionButton("相册", icon: "folder", enabled: true) {
                    camera.openArchive()
                }
                actionButton("CamShot", icon: "camera.on.rectangle", enabled: camera.hasApp) {
                    camera.openApp()
                }
                actionButton("设置", icon: "gearshape", enabled: true) {
                    camera.openCameraSettings()
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var title: some View {
        Text("相机")
            .islandFont(size: 13.5, weight: .semibold)
            .foregroundStyle(.white.opacity(0.94))
    }

    /// 浮窗拖回时，在取景框原来的落点画一个灰色中空、带柔光的吸附框。
    private var dropTarget: some View {
        ZStack {
            if camera.snapHintVisible {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.24), lineWidth: 10)
                    .blur(radius: 8)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.34), lineWidth: 3.5)
                    .shadow(color: .white.opacity(0.22), radius: 10)
            }
        }
        .frame(width: 148, height: 148)
        .animation(.easeOut(duration: 0.14), value: camera.snapHintVisible)
    }

    private var shutter: some View {
        Button {
            shutterTapped()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(camera.canShoot ? 0.9 : 0.25), lineWidth: 2)
                    .frame(width: 54, height: 54)
                Circle()
                    .fill(camera.canShoot ? Color.white : Color.white.opacity(0.24))
                    .frame(width: 42, height: 42)
                if camera.busy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.black)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!camera.canShoot)
        .help(camera.hasApp ? "拍照" : "未找到 CamShot")
        .scaleEffect(camera.busy ? 0.96 : 1)
        .animation(.easeOut(duration: 0.12), value: camera.busy)
    }

    private func shutterTapped() {
        camera.shootWithFlash()
    }

    private var reattachButton: some View {
        Button {
            camera.attachPreview()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 8.5, weight: .semibold))
                Text("收回")
                    .islandFont(size: 9.5, weight: .medium)
            }
            .foregroundStyle(.white.opacity(0.62))
            .frame(height: 24)
            .padding(.horizontal, 8)
            .background(Color.white.opacity(0.07), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help("把取景框收回岛内")
    }

    private var copyButton: some View {
        Button {
            camera.copyLastShot()
        } label: {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 20, height: 20)
                .background(Color.white.opacity(0.06), in: Circle())
        }
        .buttonStyle(.plain)
        .help("复制最近照片")
    }

    private func actionButton(
        _ title: String,
        icon: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .medium))
                Text(title)
                    .islandFont(size: 9.5, weight: .medium)
            }
            .foregroundStyle(.white.opacity(enabled ? 0.62 : 0.25))
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background(
                Color.white.opacity(enabled ? 0.07 : 0.03),
                in: Capsule(style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// 取景框本体。内嵌态允许拖出，浮窗态只负责显示、缩放和关闭。
struct CameraPreviewSurface: View {
    @ObservedObject private var camera = CameraService.shared
    @ObservedObject private var flashState = CameraFlashState.shared
    @ObservedObject private var state = CameraPanelState.shared

    let width: CGFloat
    let height: CGFloat
    let allowsDetach: Bool

    init(side: CGFloat, allowsDetach: Bool) {
        self.width = side
        self.height = side
        self.allowsDetach = allowsDetach
    }

    init(width: CGFloat, height: CGFloat, allowsDetach: Bool) {
        self.width = width
        self.height = height
        self.allowsDetach = allowsDetach
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.045))

            if let frame = camera.frame {
                Image(nsImage: frame)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(state.previewZoom)
            } else {
                placeholder
            }

            if !allowsDetach && !camera.previewTearingOff {
                CameraWindowDragHandle()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if allowsDetach {
                PreviewTearOffHandle { frame, point in
                    camera.armPreviewTearOff(from: frame, at: point)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }

            if let shot = camera.lastShot, let image = camera.lastShotImage {
                CameraThumbnailButton(
                    shot: shot,
                    image: image,
                    container: CGSize(width: width, height: height),
                    size: 28
                )
            }

            if camera.frame != nil {
                Circle()
                    .fill(liveColor)
                    .frame(width: 6, height: 6)
                    .padding(6)
                    .background(Color.black.opacity(0.3), in: Circle())
                    .padding(9)
                    .allowsHitTesting(false)
            }

            Color.white
                .opacity(flashState.flash ? 0.72 : 0)
                .allowsHitTesting(false)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .opacity(allowsDetach && camera.previewTearingOff ? 0 : 1)
    }

    private var placeholder: some View {
        VStack(spacing: 7) {
            Image(systemName: camera.hasApp ? "camera.fill" : "video.slash")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.white.opacity(0.28))
            Text(placeholderText)
                .islandFont(size: 9.5)
                .foregroundStyle(.white.opacity(0.4))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var placeholderText: String {
        if !camera.hasApp { return "未找到 CamShot" }
        if camera.needsPermission { return "未授权" }
        if camera.status.contains("响应") { return "相机没有响应" }
        return "正在打开取景"
    }

    private var liveColor: Color {
        if camera.needsPermission { return .orange }
        return Color(red: 0.32, green: 0.78, blue: 0.44)
    }

}

/// 取景框上的按下检测。用 AppKit 坐标拿到预览在屏幕上的精确矩形，
/// 再由 CameraPreviewWindowController 用鼠标监听 1:1 拖动，避免 SwiftUI 坐标和视图移除打断手势。
private struct PreviewTearOffHandle: NSViewRepresentable {
    var onPress: (NSRect, NSPoint) -> Void

    func makeNSView(context: Context) -> PreviewTearOffView {
        let view = PreviewTearOffView()
        view.onPress = onPress
        return view
    }

    func updateNSView(_ nsView: PreviewTearOffView, context: Context) {
        nsView.onPress = onPress
    }
}

/// 浮窗画面上的拖动层：只负责移动窗口，不拦截缩略图/关闭/缩放手柄。
private struct CameraWindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> CameraWindowDragView {
        CameraWindowDragView()
    }

    func updateNSView(_ nsView: CameraWindowDragView, context: Context) {}
}

/// 取景框上共用的缩放手势层：滚轮与触控板二指捏合都喂给同一个 previewZoom。
@MainActor
private class CameraZoomLayerView: NSView {
    private var pinchBaseZoom: CGFloat = 1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        installMagnifyGesture()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installMagnifyGesture()
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        CameraPanelState.shared.adjustPreviewZoom(by: event.zoomScrollDelta)
    }

    private func installMagnifyGesture() {
        let magnify = NSMagnificationGestureRecognizer(target: self, action: #selector(magnify(_:)))
        // 别让捏合手势延迟鼠标按下，否则岛内取景框拖出和浮窗拖动会变卡。
        magnify.delaysPrimaryMouseButtonEvents = false
        addGestureRecognizer(magnify)
    }

    @objc private func magnify(_ recognizer: NSMagnificationGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pinchBaseZoom = CameraPanelState.shared.previewZoom
        case .changed:
            CameraPanelState.shared.setPreviewZoom(pinchBaseZoom * (1 + recognizer.magnification))
        case .ended:
            DebugLog.line("camera zoom pinch " + String(format: "%.2f", CameraPanelState.shared.previewZoom))
        default:
            break
        }
    }
}

@MainActor
private final class CameraWindowDragView: CameraZoomLayerView {
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        CameraPreviewWindowController.shared.beginWindowDrag(at: point)
    }
}

@MainActor
private final class PreviewTearOffView: CameraZoomLayerView {
    var onPress: ((NSRect, NSPoint) -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let rectInWindow = convert(bounds, to: nil)
        let point = window.convertPoint(toScreen: event.locationInWindow)
        onPress?(window.convertToScreen(rectInWindow), point)
    }
}

/// 最近照片缩略图：默认在左下角，可拖到取景框内任意位置，单击打开原图。
struct CameraThumbnailButton: View {
    let shot: URL
    let image: NSImage
    let container: CGSize
    let size: CGFloat

    @ObservedObject private var state = CameraPanelState.shared

    private var baseX: CGFloat { 9 }
    private var baseY: CGFloat { max(0, container.height - 9 - size) }
    private var offset: CGSize {
        Self.clamp(state.thumbnailOffset, container: container, size: size)
    }

    var body: some View {
        ZStack {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color.white.opacity(0.62), lineWidth: 1)
                )
                .allowsHitTesting(false)

            // 用 AppKit 接收按下、再用控制器自己的本地监听接管拖动。
            // 岛在拖动中途收起、SwiftUI 视图被移除时，拖动和最后的落点判断仍然继续。
            CameraThumbnailInteractionView(
                shot: shot,
                image: image,
                container: container,
                size: size
            )
            .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .offset(x: baseX + offset.width, y: baseY + offset.height)
        .help("拖到对话框发送照片；岛内拖动换位置；单击打开原图")
    }

    static func clamp(_ value: CGSize, container: CGSize, size: CGFloat) -> CGSize {
        let maxX = max(-9, container.width - size - 9)
        let minY = -max(0, container.height - size - 9)
        return CGSize(
            width: min(max(value.width, -9), maxX),
            height: min(max(value.height, minY), 9)
        )
    }
}

@MainActor
final class CameraPanelState: ObservableObject {
    static let shared = CameraPanelState()

    @Published var thumbnailOffset = CGSize.zero
    @Published var draggingThumbnail = false
    @Published var previewZoom: CGFloat = 1
    var thumbnailStart = CGSize.zero

    static let zoomRange: ClosedRange<CGFloat> = 1...3

    /// 滚轮调整取景缩放：1×–3×，正数放大、负数缩小。
    func adjustPreviewZoom(by delta: CGFloat) {
        guard abs(delta) > 0.01 else { return }
        let next = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, previewZoom * exp(delta * 0.01)))
        guard abs(next - previewZoom) > 0.001 else { return }
        DebugLog.line("camera zoom " + String(format: "%.2f", next) + " delta=" + String(format: "%.1f", delta))
        withAnimation(.easeOut(duration: 0.12)) { previewZoom = next }
    }

    /// 二指捏合直接给目标缩放值：手势开始时的缩放 × (1 + magnification)，再夹到 1×–3×。
    func setPreviewZoom(_ value: CGFloat) {
        let next = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, value))
        guard abs(next - previewZoom) > 0.001 else { return }
        withAnimation(.easeOut(duration: 0.06)) { previewZoom = next }
    }

    private init() {}
}

extension CameraService {
    /// 快门按钮与空格共用：先确认可拍，再走同一套拍摄、闪光和结果回传。
    func shootWithFlash() {
        guard canShoot else { return }
        shoot()
        CameraFlashState.shared.pulse()
    }
}

@MainActor
private final class CameraFlashState: ObservableObject {
    static let shared = CameraFlashState()

    @Published var flash = false

    func pulse() {
        flash = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            withAnimation(.easeOut(duration: 0.22)) {
                self.flash = false
            }
        }
    }
}

private extension NSEvent {
    /// 触控板按像素给增量，滚轮按行给增量；统一成同一量级再喂给缩放。
    var zoomScrollDelta: CGFloat {
        hasPreciseScrollingDeltas ? scrollingDeltaY : deltaY * 12
    }
}
