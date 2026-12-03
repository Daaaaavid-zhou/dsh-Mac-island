import SwiftUI
import UniformTypeIdentifiers

/// 灵动岛内的设置页：导航分上下两行，上行已装载（再分左右两组），下行未装载。
/// 拖动未装载按钮到已装载按钮上会直接替换；左右两组互不搬动对方的内容。
struct SettingsView: View {
    @ObservedObject var settings: NavigationSettings
    @ObservedObject private var drag = SettingsDragState.shared

    private var unselectedItems: [IslandNavItem] { settings.availableItems }

    private var footerText: String {
        if settings.canAdd {
            return "同组拖动排序 · 拖到已装载按钮上替换"
        }
        return "已满 5 个 · 拖到已装载按钮上直接替换"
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
                Text("左耳与右耳分组独立，拖到对应按钮上替换")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.25))
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("已装载")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.3))

                HStack(alignment: .top, spacing: 9) {
                    groupBlock(title: "左耳", group: .left, items: settings.leftFeatures, withSettings: false)
                    Rectangle()
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 1, height: 40)
                    groupBlock(title: "右耳", group: .right, items: settings.rightFeatures, withSettings: true)
                }
                .frame(height: 46)
                .animation(.spring(response: 0.34, dampingFraction: 0.82), value: settings.items)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("未装载")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.3))
                HStack(spacing: 8) {
                    if unselectedItems.isEmpty {
                        Text("全部导航键都已装载")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.22))
                            .frame(height: 28)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) {
                                ForEach(unselectedItems) { item in
                                    pill(item, group: nil)
                                        .frame(width: 64)
                                }
                            }
                        }
                        .frame(height: 28)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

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

    private func groupBlock(
        title: String,
        group: IslandNavGroup,
        items: [IslandNavItem],
        withSettings: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.26))
            HStack(spacing: 4) {
                if items.isEmpty {
                    emptyGroupSlot(group)
                } else {
                    ForEach(items) { item in
                        pill(item, group: group)
                    }
                }
                if withSettings {
                    pill(.settings, group: .right)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func emptyGroupSlot(_ group: IslandNavGroup) -> some View {
        Text("拖入")
            .font(.system(size: 9))
            .foregroundStyle(.white.opacity(0.22))
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.02))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(0.09),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
            )
            .onDrop(
                of: [UTType.text],
                delegate: NavGroupDropDelegate(group: group, settings: settings, drag: drag)
            )
    }

    @ViewBuilder
    private func pill(_ item: IslandNavItem, group: IslandNavGroup?) -> some View {
        if item.isSettings {
            pillBody(item, selected: true)
                .help("设置固定在最右")
        } else {
            let selected = settings.items.contains(item)
            pillBody(item, selected: selected)
                .opacity(drag.dragging == item ? 0.42 : 1)
                .scaleEffect(drag.dragging == item ? 1.04 : 1)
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
                .help(selected
                    ? "同组拖动排序；拖到未装载按钮上可移除"
                    : "拖到已装载按钮上加入或替换")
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
              target != .settings, dragged != target else { return }
        let before = settings.items
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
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
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                settings.drop(dragged, onto: target)
            }
        }
        drag.reset()
        return true
    }
}

/// 空组的投放目标：只把未装载项放进这一组，不碰另一组。
private struct NavGroupDropDelegate: DropDelegate {
    let group: IslandNavGroup
    let settings: NavigationSettings
    let drag: SettingsDragState

    func dropEntered(info: DropInfo) {
        guard let dragged = drag.dragging, dragged != .settings,
              settings.group(of: dragged) == nil else { return }
        let before = settings.items
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            settings.add(dragged, to: group)
        }
        if settings.items != before { drag.liveDropApplied = true }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let dragged = drag.dragging else { return false }
        if !drag.liveDropApplied {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                settings.add(dragged, to: group)
            }
        }
        drag.reset()
        return true
    }
}
