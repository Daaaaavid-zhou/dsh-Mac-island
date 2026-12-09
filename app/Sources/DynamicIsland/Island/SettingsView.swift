import SwiftUI
import UniformTypeIdentifiers

/// 灵动岛内的设置页：导航分上下两行，上行已装载（再分左右两组），下行未装载。
/// 已装载按钮可在两只耳朵之间拖动，未装载按钮拖上去会实时预览替换；没松手就移开会自动弹回。
struct SettingsView: View {
    @ObservedObject var settings: NavigationSettings
    @ObservedObject private var drag = SettingsDragState.shared
    @ObservedObject private var power = PowerService.shared
    @AppStorage("island.navigation.showBattery") private var showBattery = true
    @AppStorage("island.capsule.lyrics") private var lyricsCapsule = true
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
                chargeLimitStatus
            }

            GeometryReader { geo in
                let gap: CGFloat = 9
                let dividerWidth: CGFloat = 1.5
                let groupWidth = max(0, (geo.size.width - gap * 2 - dividerWidth) / 2)
                HStack(alignment: .center, spacing: gap) {
                    groupBlock(group: .left, items: settings.leftFeatures)
                        .frame(width: groupWidth)
                    RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                        .fill(Color.white.opacity(0.26))
                        .frame(width: dividerWidth, height: 30)
                    groupBlock(group: .right, items: settings.rightFeatures)
                        .frame(width: groupWidth)
                }
            }
            .frame(height: 28)
            // 拖动过程中不要给布局加动画：胶囊移动会让投放目标从指针下跑开，
            // 触发连续的 enter/exit，看起来就是一闪一闪。
            .animation(drag.dragging == nil
                ? .spring(response: 0.34, dampingFraction: 0.82)
                : nil, value: settings.items)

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
                                    .background(frameTag(dropKey(item)))
                            }
                        }
                    }
                    .frame(height: 26)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(drag.hoverTray ? 0.06 : 0))
            )
            .background(frameTag(dropKey("tray")))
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
                toggleRow(
                    icon: "text.bubble",
                    title: "歌词胶囊",
                    isOn: lyricsCapsule
                ) {
                    lyricsCapsule.toggle()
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
        .coordinateSpace(name: "settings")
        .onPreferenceChange(SettingsDropFrameKey.self) { drag.frames = $0 }
        .preferredColorScheme(.dark)
        .onAppear { drag.reset() }
        .onDisappear {
            drag.restoreNow(settings)
            drag.reset()
        }
        .onChange(of: lyricsCapsule) { _, _ in
            CapsuleModel.shared.refresh()
        }
    }

    /// 直接显示 macOS「电池」里的充电上限；读不到时沿用 80% 兜底。
    /// 只读，避免岛里再维护一套和系统设置不一致的容量。
    private var chargeLimitStatus: some View {
        HStack(spacing: 4) {
            Image(systemName: "bell")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.42))
            Text("系统上限")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.36))
            Text("\(power.effectiveChargeLimit)%")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.76))
        }
        .help("跟随系统「电池」里的充电上限；充到上限时在岛上提醒")
        .fixedSize()
    }

    private func groupBlock(
        group: IslandNavGroup,
        items: [IslandNavItem]
    ) -> some View {
        GeometryReader { geo in
            HStack(spacing: 4) {
                if items.isEmpty {
                    emptyGroupSlot(group)
                } else {
                    let count = CGFloat(items.count)
                    let pillWidth = min(64, max(34, (geo.size.width - (count - 1) * 4) / count))
                    ForEach(items) { item in
                        pill(item, group: group)
                            .frame(width: pillWidth)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func emptyGroupSlot(_ group: IslandNavGroup) -> some View {
        Text("拖入")
            .font(.system(size: 9))
            .foregroundStyle(.white.opacity(0.22))
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(drag.hoverGroup == group ? 0.06 : 0.02))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(drag.hoverGroup == group ? 0.3 : 0.09),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
            )
            .background(frameTag(dropKey(group)))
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
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(drag.hoverTarget == item ? 0.55 : 0),
                            lineWidth: 1
                        )
                )
                .background(frameTag(dropKey(item)))
                .gesture(dragGesture(for: item))
                .help(selected
                    ? "拖动排序；拖到另一只耳朵会插位或换位；拖到未装载按钮上可移除"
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

    /// 用 DragGesture 自己做拖动，不用 AppKit 的 NSDraggingSession。
    /// 设置面板是 nonactivating panel，App 在后台时 .onDrag 在别的电脑上起不来；
    /// 这条路径只依赖窗口内的鼠标事件。
    private func dragGesture(for item: IslandNavItem) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("settings"))
            .onChanged { value in
                if drag.dragging == nil {
                    drag.restoreNow(settings)
                    drag.reset()
                    drag.startedUnselected = !settings.items.contains(item)
                    drag.dragging = item
                }
                guard drag.dragging == item else { return }
                drag.pointer = value.location
                updateDropTarget(at: value.location, dragged: item)
            }
            .onEnded { value in
                guard drag.dragging == item else { return }
                updateDropTarget(at: value.location, dragged: item)
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                    applyDrop(dragged: item)
                }
                drag.finish()
            }
    }

    private func updateDropTarget(at point: CGPoint, dragged: IslandNavItem) {
        for candidate in IslandNavItem.allCases {
            guard candidate != .settings, candidate != dragged,
                  let frame = drag.frames[dropKey(candidate)],
                  frame.contains(point) else { continue }
            drag.hoverTarget = candidate
            drag.hoverGroup = nil
            drag.hoverTray = false
            return
        }

        for group in [IslandNavGroup.left, .right] where settings.group(of: dragged) != group {
            if let frame = drag.frames[dropKey(group)], frame.contains(point) {
                drag.hoverGroup = group
                drag.hoverTarget = nil
                drag.hoverTray = false
                return
            }
        }

        if let tray = drag.frames[dropKey("tray")], tray.contains(point) {
            drag.hoverTray = true
            drag.hoverTarget = nil
            drag.hoverGroup = nil
            return
        }

        drag.hoverTarget = nil
        drag.hoverGroup = nil
        drag.hoverTray = false
    }

    private func applyDrop(dragged: IslandNavItem) {
        if let target = drag.hoverTarget {
            settings.drop(dragged, onto: target)
        } else if let group = drag.hoverGroup {
            if settings.group(of: dragged) != nil {
                settings.move(dragged, to: group)
            } else {
                settings.add(dragged, to: group)
            }
        } else if drag.hoverTray, settings.items.contains(dragged) {
            settings.remove(dragged)
        }
    }

    private func dropKey(_ item: IslandNavItem) -> String { "nav.pill.\(item.rawValue)" }
    private func dropKey(_ group: IslandNavGroup) -> String { "nav.group.\(group.rawValue)" }
    private func dropKey(_ raw: String) -> String { "nav.\(raw)" }

    private func frameTag(_ key: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: SettingsDropFrameKey.self,
                value: [key: proxy.frame(in: .named("settings"))]
            )
        }
    }
}

private struct SettingsDropFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

@MainActor
final class SettingsDragState: ObservableObject {
    static let shared = SettingsDragState()
    @Published var dragging: IslandNavItem?
    @Published var hoverTarget: IslandNavItem?
    @Published var hoverGroup: IslandNavGroup?
    @Published var hoverTray = false
    @Published var pointer: CGPoint = .zero
    /// 每个胶囊 / 空槽 / 未装载区在设置页坐标系里的位置；自定义拖动用它做命中测试。
    @Published var frames: [String: CGRect] = [:]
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
        hoverTarget = nil
        hoverGroup = nil
        hoverTray = false
        liveDropApplied = false
        startedUnselected = false
        previewing = false
    }

    func reset() {
        cancelRestore()
        dragging = nil
        hoverTarget = nil
        hoverGroup = nil
        hoverTray = false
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

        // 只在松手时重排。拖动中重排会让胶囊从指针下移开，
        // 触发连续的 dropEntered / dropExited，看起来就是一闪一闪。
        drag.cancelRestore()
        drag.hoverTarget = target
        drag.hoverGroup = nil
    }

    func dropExited(info: DropInfo) {
        if drag.hoverTarget == target {
            drag.hoverTarget = nil
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        drag.cancelRestore()
        guard let dragged = drag.dragging else { return false }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            settings.drop(dragged, onto: target)
        }
        drag.finish()
        return true
    }
}

/// 空组的投放目标：可接收未装载项，也可把另一只耳朵的按钮移进来。
private struct NavGroupDropDelegate: DropDelegate {
    let group: IslandNavGroup
    let settings: NavigationSettings
    let drag: SettingsDragState

    private func place(_ item: IslandNavItem) {
        if settings.group(of: item) != nil {
            settings.move(item, to: group)
        } else {
            settings.add(item, to: group)
        }
    }

    func dropEntered(info: DropInfo) {
        guard let dragged = drag.dragging, dragged != .settings,
              settings.group(of: dragged) != group else { return }
        drag.cancelRestore()
        drag.hoverGroup = group
        drag.hoverTarget = nil
    }

    func dropExited(info: DropInfo) {
        if drag.hoverGroup == group {
            drag.hoverGroup = nil
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        drag.cancelRestore()
        guard let dragged = drag.dragging else { return false }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            place(dragged)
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
        drag.hoverTarget = nil
        drag.hoverGroup = nil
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
