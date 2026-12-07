import AppKit
import SwiftUI

/// 展开态相机面板：左边是 CamShot 的实时取景，右边是快门与归档入口。
struct CameraPanelView: View {
    @ObservedObject private var camera = CameraService.shared
    @ObservedObject private var flashState = CameraFlashState.shared

    var body: some View {
        HStack(spacing: 14) {
            preview
            controls
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }

    private var preview: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.045))

            if let frame = camera.frame {
                Image(nsImage: frame)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(badgeColor)
                        .frame(width: 5, height: 5)
                    Text(badgeText)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.38), in: Capsule(style: .continuous))

                Spacer(minLength: 0)

                HStack(alignment: .bottom, spacing: 0) {
                    if let shot = camera.lastShot, let image = camera.lastShotImage {
                        Button {
                            NSWorkspace.shared.open(shot)
                        } label: {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 28, height: 28)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(Color.white.opacity(0.62), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("打开最近照片")
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(9)

            Color.white
                .opacity(flashState.flash ? 0.72 : 0)
                .allowsHitTesting(false)
        }
        .frame(width: 148, height: 148)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var placeholder: some View {
        VStack(spacing: 7) {
            Image(systemName: camera.hasApp ? "camera.fill" : "video.slash")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.white.opacity(0.28))
            Text(camera.hasApp ? "正在打开取景" : "未找到 CamShot")
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var badgeColor: Color {
        if !camera.hasApp { return Color.white.opacity(0.25) }
        if camera.needsPermission { return Color.orange }
        if camera.frame != nil { return Color(red: 0.32, green: 0.78, blue: 0.44) }
        return Color.white.opacity(0.32)
    }

    private var badgeText: String {
        if !camera.hasApp { return "离线" }
        if camera.needsPermission { return "未授权" }
        if camera.frame != nil { return "实时" }
        return "连接中"
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("相机")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                Text("dsh-camera")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.3))
                Spacer(minLength: 0)
                if camera.lastShot != nil {
                    copyButton
                }
            }

            Text(camera.status)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(camera.needsPermission ? 0.72 : 0.46))
                .lineLimit(2)
                .frame(height: 28, alignment: .topLeading)

            Spacer(minLength: 0)

            HStack(spacing: 13) {
                shutter
                VStack(alignment: .leading, spacing: 3) {
                    Text(camera.lastShot == nil ? "照片存入 CamShot" : "最近照片")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.4))
                    Text(camera.lastShot?.lastPathComponent ?? "快门后自动归档")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.white.opacity(0.26))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            Spacer(minLength: 0)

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

    private var shutter: some View {
        Button {
            shutterTapped()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(camera.canShoot ? 0.9 : 0.25), lineWidth: 2)
                    .frame(width: 54, height: 54)
                Circle()
                    .fill(Color.white.opacity(camera.canShoot ? 0.94 : 0.24))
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
        guard camera.canShoot else { return }
        camera.shoot()
        flashState.pulse()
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
                    .font(.system(size: 9.5, weight: .medium))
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
