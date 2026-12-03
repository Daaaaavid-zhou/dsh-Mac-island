import SwiftUI
import UniformTypeIdentifiers

/// 灵动岛内的设置页：导航按钮排成一行，拖动排序，未选按钮拖到已选按钮上替换。
/// 不再单独开系统窗口，避免设置和岛本身分家。
struct SettingsView: View {
    @ObservedObject var settings: NavigationSettings

    @ObservedObject private var drag = SettingsDragState.shared

    private var selectedItems: [IslandNavItem] {
        settings.items.filter { !$0.isSettings }
    }

    private var unselectedItems: [IslandNavItem] { settings.availableItems }

    private var footerText: String {
        settings.canAdd ? "拖动排序 · 自动保存" : "已满 5 个 · 拖入未选项可替换"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                Text("灵动岛设置")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 0)
            }

            HStack(spacing: 5) {
                Text("导航栏")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                Text("拖动排序，虚线按钮拖到实心按钮上替换")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.25))
                Spacer(minLength: 0)
            }

            HStack(spacing: 4) {
                ForEach(selectedItems) { item in
                    pill(item)
                }
                if !unselectedItems.isEmpty {
                    RoundedRectangle(cornerRadius: 0.5)
                        .fill(Color.white.opacity(0.14))
                        .frame(width: 1, height: 18)
                        .padding(.horizontal, 1)
                }
                ForEach(unselectedItems) { item in
                    pill(item)
                }
                pill(.settings)
            }
            .frame(height: 30)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: settings.items)

            Divider().overlay(Color.white.opacity(0.07))

            HStack(spacing: 8) {
                Image(systemName: "power")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
                Text("开机自启")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                Spacer(minLength: 8)
                Button {
                    settings.setLaunchAtLogin(!settings.launchAtLogin)
                } label: {
                    HStack(spacing: 0) {
                        if settings.launchAtLogin { Spacer(minLength: 0) }
                        Circle()
                            .fill(Color.white.opacity(0.92))
                            .frame(width: 13, height: 13)
                            .padding(2)
                        if !settings.launchAtLogin { Spacer(minLength: 0) }
                    }
                    .frame(width: 32, height: 17)
                    .background(
                        Capsule(style: .continuous)
                            .fill(settings.launchAtLogin
                                ? Color(red: 0.32, green: 0.58, blue: 0.96)
                                : Color.white.opacity(0.12))
                    )
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .help(settings.launchAtLogin ? "关闭开机自启" : "开启开机自启")
            }

            HStack(spacing: 8) {
                Text(footerText)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.24))
                Spacer(minLength: 0)
                if let error = settings.errorMessage {
                    Text(error)
                        .font(.system(size: 9))
                        .foregroundStyle(Color.orange.opacity(0.9))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preferredColorScheme(.dark)
        .onAppear { drag.reset() }
        .onDisappear { drag.reset() }
    }

    @ViewBuilder
    private func pill(_ item: IslandNavItem) -> some View {
        if item.isSettings {
            pillBody(item, selected: true)
                .help("设置固定在最右")
        } else {
            let selected = settings.items.contains(item)
            pillBody(item, selected: selected)
                .opacity(drag.dragging == item ? 0.42 : 1)
                .onDrag {
                    drag.dragging = item
                    drag.liveDropApplied = false
                    return NSItemProvider(object: item.rawValue as NSString)
                }
                .onDrop(
                    of: [UTType.text],
                    delegate: NavPillDropDelegate(
                        target: item,
                        settings: settings,
                        drag: drag
                    )
                )
                .help(selected ? "拖动排序；拖到虚线按钮上可移除" : "拖到已选按钮上加入导航栏")
        }
    }

    private func pillBody(_ item: IslandNavItem, selected: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: item.icon)
                .font(.system(size: 9.5, weight: .medium))
            Text(item.shortTitle)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(selected ? 0.88 : 0.36))
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .background(
            Capsule(style: .continuous)
                .fill(Color.white.opacity(selected ? 0.1 : 0.025))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    Color.white.opacity(selected ? 0 : 0.09),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )
        )
        .contentShape(Capsule(style: .continuous))
    }

}

@MainActor
final class SettingsDragState: ObservableObject {
    static let shared = SettingsDragState()
    @Published var dragging: IslandNavItem?
    @Published var liveDropApplied = false
    private init() {}

    func reset() {
        dragging = nil
        liveDropApplied = false
    }
}

/// 每个胶囊自己的投放目标。SwiftUI 在这个 macOS SDK 上只暴露 delegate 版本。
private struct NavPillDropDelegate: DropDelegate {
    let target: IslandNavItem
    let settings: NavigationSettings
    let drag: SettingsDragState

    func dropEntered(info: DropInfo) {
        guard let dragged = drag.dragging, dragged != .settings,
              target != .settings, dragged != target,
              settings.items.contains(target) else { return }
        let before = settings.items
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            settings.drop(dragged, onto: target)
        }
        if settings.items != before { drag.liveDropApplied = true }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let dragged = drag.dragging else { return false }
        if !drag.liveDropApplied {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                settings.drop(dragged, onto: target)
            }
        }
        drag.reset()
        return true
    }
}