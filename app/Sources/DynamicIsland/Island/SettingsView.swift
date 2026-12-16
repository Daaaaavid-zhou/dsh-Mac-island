import SwiftUI

private enum NavMotion {
    /// 胶囊让位、松手落位、取消弹回统一用这一条弹簧，避免两段动画叠在一起。
    static let reorder: Animation = .spring(response: 0.38, dampingFraction: 0.86)
    static let lift: Animation = .spring(response: 0.24, dampingFraction: 0.78)
    static let hover: Animation = .easeOut(duration: 0.14)
    static let liftScale: CGFloat = 1.05
    static let leaveDelay: TimeInterval = 0.12
    static let settleDelay: TimeInterval = 0.42
}

/// 灵动岛内的设置页：导航分上下两行，上行已装载（再分左右两组），下行未装载。
/// 拖动由整行容器接管：实时预览会移除、移动被拖动的胶囊，
/// 手势如果挂在胶囊自己身上会在重排瞬间中断。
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
                        .background(frameTag(dropKey(IslandNavGroup.left)))
                    RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                        .fill(Color.white.opacity(0.26))
                        .frame(width: dividerWidth, height: 30)
                    groupBlock(group: .right, items: settings.rightFeatures)
                        .frame(width: groupWidth)
                        .background(frameTag(dropKey(IslandNavGroup.right)))
                }
            }
            .frame(height: 28)
            .contentShape(Rectangle())
            .gesture(navDragGesture())
            .animation(NavMotion.reorder, value: settings.items)

            HStack(alignment: .center, spacing: 9) {
                if unselectedItems.isEmpty {
                    Text("全部导航键都已装载")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.22))
                        .frame(height: 26)
                    Spacer(minLength: 0)
                } else {
                    GeometryReader { geo in
                        let pillWidth = Self.pillWidth(count: unselectedItems.count, width: geo.size.width)
                        HStack(spacing: 4) {
                            ForEach(unselectedItems) { item in
                                pill(item, group: nil)
                                    .frame(width: pillWidth)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 26)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 26)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(drag.hoverTray ? 0.06 : 0))
            )
            .background(frameTag(dropKey("tray")))
            .gesture(navDragGesture())
            .animation(NavMotion.reorder, value: unselectedItems)
            .animation(NavMotion.hover, value: drag.hoverTray)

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
        .overlay(alignment: .topLeading) { dragGhostLayer }
        .coordinateSpace(name: "settings")
        .onPreferenceChange(SettingsDropFrameKey.self) { drag.frames = $0 }
        .preferredColorScheme(.dark)
        .onAppear { drag.reset() }
        .onDisappear {
            drag.cancel(settings)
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

    @ViewBuilder
    private var dragGhostLayer: some View {
        if let item = drag.dragging {
            let selected = settings.items.contains(item)
            pillBody(item, selected: selected)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.45), radius: 8, x: 0, y: 4)
                .frame(width: drag.ghostFrame.width, height: drag.ghostFrame.height)
                .scaleEffect(drag.ghostScale)
                .position(x: drag.ghostFrame.midX, y: drag.ghostFrame.midY)
                .animation(NavMotion.hover, value: selected)
                .allowsHitTesting(false)
        }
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
                    let pillWidth = Self.pillWidth(count: items.count, width: geo.size.width)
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
            .animation(NavMotion.hover, value: drag.hoverGroup)
    }

    @ViewBuilder
    private func pill(_ item: IslandNavItem, group: IslandNavGroup?) -> some View {
        if item.isSettings {
            pillBody(item, selected: true)
                .help("设置固定在最右")
        } else {
            let selected = settings.items.contains(item)
            let isDragged = drag.dragging == item
            ZStack {
                pillBody(item, selected: selected)
                    .opacity(isDragged ? 0 : 1)
                if isDragged {
                    placeholderPill()
                }
            }
            .background(frameTag(dropKey(item)))
            .help(selected
                ? "拖动排序；拖到另一组会插位或换位；拖到未装载区可移除"
                : "拖到上方左右两组加入或替换")
        }
    }

    private func placeholderPill() -> some View {
        Capsule(style: .continuous)
            .fill(Color.white.opacity(0.025))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(0.18),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
            )
            .frame(maxWidth: .infinity)
            .frame(height: 26)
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
    private func navDragGesture() -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("settings"))
            .onChanged { value in
                handleDragChanged(value)
            }
            .onEnded { value in
                finishDrag(at: value.location)
            }
    }

    private func handleDragChanged(_ value: DragGesture.Value) {
        if drag.dragging == nil || drag.isSettling {
            guard let item = item(at: value.startLocation),
                  let source = drag.frames[dropKey(item)] else { return }
            if drag.isSettling {
                drag.finishSettling()
            }
            let grabOffset = CGSize(
                width: value.startLocation.x - source.minX,
                height: value.startLocation.y - source.minY
            )
            drag.begin(
                item: item,
                sourceFrame: source,
                grabOffset: grabOffset,
                pointer: value.location,
                settings: settings
            )
            logDrag("begin \(item.rawValue) start=\(format(value.startLocation)) source=\(format(source))")
        }

        guard drag.dragging != nil, !drag.isSettling else { return }
        drag.moveGhost(to: value.location)
        updateLivePreview(at: value.location)
    }

    private func updateLivePreview(at point: CGPoint) {
        guard let dragged = drag.dragging else { return }

        let proposal = preview(at: point, dragged: dragged)
        let nextGroup: IslandNavGroup? = proposal.valid ? proposal.group : nil
        let wasSelected = drag.originalLeft.contains(dragged) || drag.originalRight.contains(dragged)
        let nextTray = proposal.valid && proposal.tray && wasSelected
        if drag.hoverGroup != nextGroup { drag.hoverGroup = nextGroup }
        if drag.hoverTray != nextTray { drag.hoverTray = nextTray }

        guard proposal.valid else {
            drag.scheduleRestore(settings)
            return
        }
        drag.cancelRestore()
        if proposal.left != settings.leftFeatures || proposal.right != settings.rightFeatures {
            settings.preview(left: proposal.left, right: proposal.right)
            logDrag("preview \(dragged.rawValue) L[\(names(proposal.left))] R[\(names(proposal.right))]")
        }
    }

    private func finishDrag(at point: CGPoint) {
        guard let dragged = drag.dragging, !drag.isSettling else { return }
        drag.cancelRestore()

        let proposal = preview(at: point, dragged: dragged)
        let finalLeft = proposal.valid ? proposal.left : drag.originalLeft
        let finalRight = proposal.valid ? proposal.right : drag.originalRight
        let changed = finalLeft != drag.originalLeft || finalRight != drag.originalRight

        if changed {
            settings.commitPreview(left: finalLeft, right: finalRight)
        } else if settings.leftFeatures != finalLeft || settings.rightFeatures != finalRight {
            settings.preview(left: finalLeft, right: finalRight)
        }

        let target = slotFrame(for: dragged, left: finalLeft, right: finalRight) ?? drag.ghostFrame
        logDrag("end \(dragged.rawValue) valid=\(proposal.valid) L[\(names(finalLeft))] R[\(names(finalRight))]")
        drag.beginSettling(to: target)
    }

    private func item(at point: CGPoint) -> IslandNavItem? {
        for item in IslandNavItem.allCases where item != .settings {
            if let frame = drag.frames[dropKey(item)], frame.contains(point) {
                return item
            }
        }
        return nil
    }

    private func preview(at point: CGPoint, dragged: IslandNavItem) -> DragProposal {
        let left = drag.originalLeft
        let right = drag.originalRight
        guard let leftFrame = drag.frames[dropKey(IslandNavGroup.left)],
              let rightFrame = drag.frames[dropKey(IslandNavGroup.right)] else {
            return DragProposal(valid: false, left: left, right: right, group: nil, tray: false)
        }

        let rowMinY = min(leftFrame.minY, rightFrame.minY)
        let rowMaxY = max(leftFrame.maxY, rightFrame.maxY)
        if point.y >= rowMinY && point.y <= rowMaxY,
           point.x >= leftFrame.minX && point.x <= rightFrame.maxX {
            let dividerMidX = (leftFrame.maxX + rightFrame.minX) / 2
            let group: IslandNavGroup = point.x < dividerMidX ? .left : .right
            let frame = group == .left ? leftFrame : rightFrame
            let arranged = arrange(
                dragged,
                in: group,
                frame: frame,
                point: point,
                originalLeft: left,
                originalRight: right
            )
            return DragProposal(
                valid: true,
                left: arranged.left,
                right: arranged.right,
                group: group,
                tray: false
            )
        }

        if let tray = drag.frames[dropKey("tray")], tray.contains(point) {
            var nextLeft = left
            var nextRight = right
            if nextLeft.contains(dragged) {
                nextLeft.removeAll { $0 == dragged }
            } else if nextRight.contains(dragged) {
                nextRight.removeAll { $0 == dragged }
            }
            return DragProposal(valid: true, left: nextLeft, right: nextRight, group: nil, tray: true)
        }

        return DragProposal(valid: false, left: left, right: right, group: nil, tray: false)
    }

    private func arrange(
        _ dragged: IslandNavItem,
        in group: IslandNavGroup,
        frame: CGRect,
        point: CGPoint,
        originalLeft: [IslandNavItem],
        originalRight: [IslandNavItem]
    ) -> (left: [IslandNavItem], right: [IslandNavItem]) {
        var nextLeft = originalLeft
        var nextRight = originalRight
        let originalGroup: IslandNavGroup? =
            originalLeft.contains(dragged) ? .left :
            (originalRight.contains(dragged) ? .right : nil)
        let destination = group == .left ? originalLeft : originalRight
        let capacity = group == .left ? NavigationSettings.leftCapacity : NavigationSettings.rightCapacity

        func index(for slotWidth: CGFloat, limit: Int) -> Int {
            let raw = Int(floor((point.x - frame.minX) / (slotWidth + 4)))
            return min(max(0, raw), max(0, limit))
        }

        // 1. 同组排序：把原位置的胶囊拿出来，按落点槽位重新插入。
        if originalGroup == group {
            let slotWidth = Self.pillWidth(count: destination.count, width: frame.width)
            let targetIndex = index(for: slotWidth, limit: destination.count - 1)
            var reordered = destination
            reordered.removeAll { $0 == dragged }
            reordered.insert(dragged, at: min(targetIndex, reordered.count))
            if group == .left { nextLeft = reordered } else { nextRight = reordered }
            return (nextLeft, nextRight)
        }

        // 2. 目标组还有空位：插到落点槽位；来源组同步移除。
        if destination.count < capacity {
            let slotWidth = Self.pillWidth(count: destination.count + 1, width: frame.width)
            let targetIndex = index(for: slotWidth, limit: destination.count)
            var inserted = destination
            inserted.insert(dragged, at: targetIndex)
            if originalGroup == .left { nextLeft.removeAll { $0 == dragged } }
            if originalGroup == .right { nextRight.removeAll { $0 == dragged } }
            if group == .left { nextLeft = inserted } else { nextRight = inserted }
            return (nextLeft, nextRight)
        }

        // 3. 目标组已满：替换落点槽位；从另一组来的把原位置换成被替换的胶囊。
        let slotWidth = Self.pillWidth(count: destination.count, width: frame.width)
        let targetIndex = index(for: slotWidth, limit: destination.count - 1)
        var replaced = destination
        let victim = replaced[targetIndex]
        replaced[targetIndex] = dragged
        if originalGroup == .left, let sourceIndex = nextLeft.firstIndex(of: dragged) {
            nextLeft[sourceIndex] = victim
        } else if originalGroup == .right, let sourceIndex = nextRight.firstIndex(of: dragged) {
            nextRight[sourceIndex] = victim
        }
        if group == .left { nextLeft = replaced } else { nextRight = replaced }
        return (nextLeft, nextRight)
    }

    private func slotFrame(
        for item: IslandNavItem,
        left: [IslandNavItem],
        right: [IslandNavItem]
    ) -> CGRect? {
        if let index = left.firstIndex(of: item), let frame = drag.frames[dropKey(IslandNavGroup.left)] {
            let width = Self.pillWidth(count: left.count, width: frame.width)
            let y = frame.minY + max(0, (frame.height - 26) / 2)
            return CGRect(x: frame.minX + CGFloat(index) * (width + 4), y: y, width: width, height: 26)
        }
        if let index = right.firstIndex(of: item), let frame = drag.frames[dropKey(IslandNavGroup.right)] {
            let width = Self.pillWidth(count: right.count, width: frame.width)
            let y = frame.minY + max(0, (frame.height - 26) / 2)
            return CGRect(x: frame.minX + CGFloat(index) * (width + 4), y: y, width: width, height: 26)
        }
        let selected = left + right
        let unselected = IslandNavItem.allCases.filter { $0 != .settings && !selected.contains($0) }
        if let index = unselected.firstIndex(of: item), let frame = drag.frames[dropKey("tray")] {
            let width = Self.pillWidth(count: unselected.count, width: frame.width)
            let y = frame.minY + max(0, (frame.height - 26) / 2)
            return CGRect(x: frame.minX + CGFloat(index) * (width + 4), y: y, width: width, height: 26)
        }
        return nil
    }

    private static func pillWidth(count: Int, width: CGFloat) -> CGFloat {
        let n = CGFloat(max(1, count))
        return min(64, max(34, (width - max(0, n - 1) * 4) / n))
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

    private func names(_ items: [IslandNavItem]) -> String {
        items.map(\.rawValue).joined(separator: ",")
    }

    private func format(_ point: CGPoint) -> String {
        String(format: "%.1f,%.1f", point.x, point.y)
    }

    private func format(_ rect: CGRect) -> String {
        String(format: "%.1f,%.1f %.1fx%.1f", rect.minX, rect.minY, rect.width, rect.height)
    }

    private func logDrag(_ message: @autoclosure () -> String) {
        guard ProcessInfo.processInfo.environment["ISLAND_DRAG_DEBUG"] == "1" else { return }
        DebugLog.line("navdrag: \(message())")
    }
}

private struct DragProposal {
    let valid: Bool
    let left: [IslandNavItem]
    let right: [IslandNavItem]
    let group: IslandNavGroup?
    let tray: Bool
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
    @Published var hoverGroup: IslandNavGroup?
    @Published var hoverTray = false
    @Published var ghostFrame: CGRect = .zero
    @Published var ghostScale: CGFloat = 1

    /// 每个胶囊 / 分组 / 未装载区在设置页坐标系里的位置。
    /// 不参与 UI 渲染，不需要触发视图刷新。
    var frames: [String: CGRect] = [:]

    private(set) var originalLeft: [IslandNavItem] = []
    private(set) var originalRight: [IslandNavItem] = []
    private(set) var isSettling = false

    private var grabOffset: CGSize = .zero
    private var restoreWork: DispatchWorkItem?
    private var settleWork: DispatchWorkItem?
    private var session = 0

    private init() {}

    func begin(
        item: IslandNavItem,
        sourceFrame: CGRect,
        grabOffset: CGSize,
        pointer: CGPoint,
        settings: NavigationSettings
    ) {
        if isSettling { finishSettling() }
        cancelRestore()
        session += 1
        let token = session

        originalLeft = settings.leftFeatures
        originalRight = settings.rightFeatures
        self.grabOffset = grabOffset
        ghostFrame = CGRect(
            x: pointer.x - grabOffset.width,
            y: pointer.y - grabOffset.height,
            width: sourceFrame.width,
            height: sourceFrame.height
        )
        ghostScale = 1
        dragging = item
        hoverGroup = nil
        hoverTray = false
        isSettling = false

        DispatchQueue.main.async { [weak self] in
            guard let self, self.session == token,
                  self.dragging == item, !self.isSettling else { return }
            withAnimation(NavMotion.lift) {
                self.ghostScale = NavMotion.liftScale
            }
        }
    }

    func moveGhost(to point: CGPoint) {
        guard dragging != nil, !isSettling else { return }
        ghostFrame.origin = CGPoint(
            x: point.x - grabOffset.width,
            y: point.y - grabOffset.height
        )
    }

    /// 离开有效投放区后等一小段再弹回，给“从一个槽位滑到隔壁”留缓冲。
    func scheduleRestore(_ settings: NavigationSettings) {
        cancelRestore()
        guard dragging != nil, !isSettling,
              (settings.leftFeatures != originalLeft || settings.rightFeatures != originalRight) else {
            return
        }
        let token = session
        let work = DispatchWorkItem { [weak self, weak settings] in
            guard let self, let settings, self.session == token,
                  self.dragging != nil, !self.isSettling else { return }
            self.restoreWork = nil
            settings.preview(left: self.originalLeft, right: self.originalRight)
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NavMotion.leaveDelay, execute: work)
    }

    func cancelRestore() {
        restoreWork?.cancel()
        restoreWork = nil
    }

    /// 松手后先让浮起的胶囊落到最终槽位，等落位动画结束再撤掉它和占位。
    func beginSettling(to target: CGRect) {
        cancelRestore()
        settleWork?.cancel()
        settleWork = nil
        let token = session
        isSettling = true
        hoverGroup = nil
        hoverTray = false

        withAnimation(NavMotion.reorder) {
            ghostFrame = target
            ghostScale = 1
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.session == token, self.isSettling else { return }
            self.settleWork = nil
            self.isSettling = false
            self.dragging = nil
            self.hoverGroup = nil
            self.hoverTray = false
        }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NavMotion.settleDelay, execute: work)
    }

    func finishSettling() {
        guard isSettling else { return }
        settleWork?.cancel()
        settleWork = nil
        isSettling = false
        dragging = nil
        hoverGroup = nil
        hoverTray = false
    }

    /// 面板收起时若还在拖动，只把内存预览退回原始排列，不写 UserDefaults。
    func cancel(_ settings: NavigationSettings) {
        cancelRestore()
        guard dragging != nil, !isSettling else { return }
        if settings.leftFeatures != originalLeft || settings.rightFeatures != originalRight {
            settings.preview(left: originalLeft, right: originalRight)
        }
    }

    func reset() {
        cancelRestore()
        settleWork?.cancel()
        settleWork = nil
        session += 1
        dragging = nil
        hoverGroup = nil
        hoverTray = false
        ghostFrame = .zero
        ghostScale = 1
        isSettling = false
        originalLeft = []
        originalRight = []
        grabOffset = .zero
    }
}
