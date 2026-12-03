import SwiftUI
import UniformTypeIdentifiers

/// 灵动岛内的设置页：导航分上下两行，上行已装载（再分左右两组），下行未装载。
/// 拖动未装载按钮到已装载按钮上会实时预览替换；没松手就移开会自动弹回。
struct SettingsView: View {
    @ObservedObject var settings: NavigationSettings
    @ObservedObject private var drag = SettingsDragState.shared
    @AppStorage("island.navigation.showBattery") private var showBattery = true
    @AppStorage("island.charging.reminderLevel") private var reminderLevel = 80

    private var unselectedItems: [IslandNavItem] { settings.availableItems }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                Text("灵动岛设置")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 0)
                chargeReminderControl
            }

            HStack(alignment: .center, spacing: 9) {
                groupBlock(group: .left, items: settings.leftFeatures)
                RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                    .fill(Color.white.opacity(0.26))
                    .frame(width: 1.5, height: 30)
                groupBlock(group: .right, items: settings.rightFeatures)
            }
            .frame(height: 28)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: settings.items)

            HStack(alignment: .center, spacing: 9) {
                if unselectedItems.isEmpty {
                    Text("全部导航键都已装载")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.22))
                        .frame(height: 26)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(unselectedItems) { item in
                                pill(item, group: nil)
                                    .frame(width: 64)
                            }
                        }
                    }
                    .frame(height: 26)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onDrop(
                of: [UTType.text],
                delegate: NavTrayDropDelegate(settings: settings, drag: drag)
            )

            Divider().overlay(Color.white.opacity(0.07))

            HStack(spacing: 14) {
                toggleRow(
                    icon: "power",
                    title: "开机自启",
                    isOn: settings.launchAtLogin
                ) {
                    settings.setLaunchAtLogin(!settings.launchAtLogin)
                }
                toggleRow(
                    icon: "battery.50percent",
                    title: "显示电量",
                    isOn: showBattery
                ) {
                    showBattery.toggle()
                }
                Spacer(minLength: 0)
            }

            if let error = settings.errorMessage {
                Text(error)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.orange.opacity(0.9))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preferredColorScheme(.dark)
        .onAppear { drag.reset() }
        .onDisappear {
            drag.restoreNow(settings)
            drag.reset()
        }
    }

    /// 充到设定容量时在岛上提醒；放在标题行右侧，避免增加设置页高度。
    private var chargeReminderControl: some View {
        HStack(spacing: 3) {
            Image(systemName: "bell")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(reminderLevel > 0 ? 0.48 : 0.28))
            Text("充到")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.38))

            ForEach([80, 90, 100], id: \.self) { level in
                Button {
                    reminderLevel = level
                } label: {
                    Text("\(level)%")
                        .font(.system(size: 8.8, weight: .semibold))
                        .foregroundStyle(.white.opacity(reminderLevel == level ? 0.94 : 0.38))
                        .frame(width: level == 100 ? 30 : 27, height: 16)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(reminderLevel == level ? 0.13 : 0))
                        )
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .help("充到 \(level)% 时提醒")
            }

            Button {
                reminderLevel = 0
            } label: {
                Text("关")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(reminderLevel == 0 ? 0.9 : 0.32))
                    .frame(width: 18, height: 16)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(reminderLevel == 0 ? 0.12 : 0))
                    )
                    .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .help("关闭充电提醒")
        }
        .fixedSize()
    }

    private func groupBlock(
        group: IslandNavGroup,
        items: [IslandNavItem]
    ) -> some View {
        HStack(spacing: 4) {
            if items.isEmpty {
                emptyGroupSlot(group)
            } else {
                ForEach(items) { item in
                    pill(item, group: group)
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
            .frame(height: 26)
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
                    drag.restoreNow(settings)
                    drag.reset()
                    drag.startedUnselected = !settings.items.contains(item)
                    drag.dragging = item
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
            if item == .vpn {
                VPNGlyph(size: 9.5, opacity: selected ? 0.88 : 0.36)
            } else {
                Image(systemName: item.icon)
                    .font(.system(size: 9.5, weight: .medium))
            }
            Text(item.shortTitle)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.white.opacity(selected ? 0.88 : 0.36))
        .frame(maxWidth: .infinity)
        .frame(height: 26)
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

    private func toggleRow(
        icon: String,
        title: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.48))
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.76))
            Button(action: action) {
                HStack(spacing: 0) {
                    if isOn { Spacer(minLength: 0) }
                    Circle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 13, height: 13)
                        .padding(2)
                    if !isOn { Spacer(minLength: 0) }
                }
                .frame(width: 32, height: 17)
                .background(
                    Capsule(style: .continuous)
                        .fill(isOn
                            ? Color(red: 0.32, green: 0.58, blue: 0.96)
                            : Color.white.opacity(0.12))
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .help(isOn ? "关闭\(title)" : "开启\(title)")
        }
    }
}

@MainActor
final class SettingsDragState: ObservableObject {
    static let shared = SettingsDragState()
    @Published var dragging: IslandNavItem?
    @Published var liveDropApplied = false
    /// 这次拖动是不是从「未装载」区开始的；回到未装载区时要弹回预览。
    var startedUnselected = false

    private(set) var previewing = false
    private(set) var previewLeft: [IslandNavItem] = []
    private(set) var previewRight: [IslandNavItem] = []
    private var restoreWork: DispatchWorkItem?

    private init() {}

    /// 第一次进入投放目标时记住原始排列；后续换目标都基于这份原始排列预演。
    func capture(_ settings: NavigationSettings) {
        guard !previewing else { return }
        previewLeft = settings.leftFeatures
        previewRight = settings.rightFeatures
        previewing = true
    }

    /// 离开投放目标后延迟弹回，给“从一个胶囊滑到隔壁”留一点缓冲。
    func scheduleRestore(_ settings: NavigationSettings) {
        cancelRestore()
        let work = DispatchWorkItem { [weak self, weak settings] in
            guard let self, let settings, self.previewing, self.dragging != nil else { return }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                settings.restore(left: self.previewLeft, right: self.previewRight)
            }
            self.previewing = false
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func cancelRestore() {
        restoreWork?.cancel()
        restoreWork = nil
    }

    /// 拖到未装载区域时立即恢复，不留中间态。
    func restoreNow(_ settings: NavigationSettings) {
        cancelRestore()
        guard previewing else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            settings.restore(left: previewLeft, right: previewRight)
        }
        previewing = false
    }

    func finish() {
        cancelRestore()
        dragging = nil
        liveDropApplied = false
        startedUnselected = false
        previewing = false
    }

    func reset() {
        cancelRestore()
        dragging = nil
        liveDropApplied = false
        startedUnselected = false
        previewing = false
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

        // 从「未装载」拖上来做了替换预览，又移回未装载区：先弹回，不要当成移除。
        if drag.previewing, drag.startedUnselected, !settings.items.contains(target) {
            drag.restoreNow(settings)
            return
        }

        drag.cancelRestore()
        drag.capture(settings)
        let before = settings.items
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            settings.drop(dragged, onto: target)
        }
        if settings.items != before { drag.liveDropApplied = true }
    }

    func dropExited(info: DropInfo) {
        guard drag.dragging != nil else { return }
        drag.scheduleRestore(settings)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        drag.cancelRestore()
        guard let dragged = drag.dragging else { return false }
        if !drag.liveDropApplied {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                settings.drop(dragged, onto: target)
            }
        }
        drag.finish()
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
        drag.cancelRestore()
        drag.capture(settings)
        let before = settings.items
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            settings.add(dragged, to: group)
        }
        if settings.items != before { drag.liveDropApplied = true }
    }

    func dropExited(info: DropInfo) {
        guard drag.dragging != nil else { return }
        drag.scheduleRestore(settings)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        drag.cancelRestore()
        guard let dragged = drag.dragging else { return false }
        if !drag.liveDropApplied {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                settings.add(dragged, to: group)
            }
        }
        drag.finish()
        return true
    }
}

/// 未装载区域：拖回来立即把预览的替换弹回；在这里松手则把一个已装载项移除。
private struct NavTrayDropDelegate: DropDelegate {
    let settings: NavigationSettings
    let drag: SettingsDragState

    func dropEntered(info: DropInfo) {
        drag.restoreNow(settings)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let dragged = drag.dragging else { return false }
        if settings.items.contains(dragged) {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                settings.remove(dragged)
            }
        }
        drag.reset()
        return true
    }
}
