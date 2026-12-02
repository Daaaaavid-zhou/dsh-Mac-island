import AppKit
import SwiftUI

/// 独立设置窗口：不挤占灵动岛本身的高度，调整后立即生效。
struct SettingsView: View {
    @ObservedObject var settings: NavigationSettings
    var onClose: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                Text("灵动岛设置")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("关闭")
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("导航栏")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Text("最多同时显示 5 个，设置键固定在最后")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.3))
            }

            VStack(spacing: 5) {
                ForEach(settings.items) { item in
                    row(item)
                }
            }

            if !settings.availableItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("添加功能")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.38))
                    HStack(spacing: 7) {
                        ForEach(settings.availableItems) { item in
                            Button {
                                settings.add(item)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 8, weight: .bold))
                                    Image(systemName: item.icon)
                                        .font(.system(size: 9))
                                    Text(item.title)
                                        .font(.system(size: 9.5, weight: .medium))
                                }
                                .foregroundStyle(.white.opacity(settings.canAdd ? 0.68 : 0.22))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(Color.white.opacity(0.07)))
                            }
                            .buttonStyle(.plain)
                            .disabled(!settings.canAdd)
                            .help(settings.canAdd ? "添加到导航栏" : "已达到 5 个上限")
                        }
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.08))

            HStack(spacing: 10) {
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                VStack(alignment: .leading, spacing: 2) {
                    Text("开机自启")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                    Text("登录后自动打开灵动岛")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.3))
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            if let error = settings.errorMessage {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.orange.opacity(0.9))
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            Text("调整会立即保存")
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.22))
        }
        .padding(18)
        .frame(width: 360, height: 430, alignment: .topLeading)
        .background(Color.black)
        .preferredColorScheme(.dark)
    }

    private func row(_ item: IslandNavItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.58))
                .frame(width: 18)
            Text(item.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
            Spacer()
            if item.isSettings {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.25))
            } else {
                Button { settings.moveUp(item) } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("上移")
                Button { settings.moveDown(item) } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("下移")
                Button { settings.remove(item) } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.35))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("从导航栏移除")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.055)))
    }
}

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var panel: NSPanel?

    func show() {
        if panel == nil { makePanel() }
        NSApp.activate(ignoringOtherApps: true)
        panel?.center()
        panel?.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
    }

    private func makePanel() {
        let root = SettingsView(settings: NavigationSettings.shared) { [weak self] in
            self?.close()
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 430),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "灵动岛设置"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .black
        panel.isOpaque = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.contentView = NSHostingView(rootView: root)
        self.panel = panel
    }
}
