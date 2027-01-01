import SwiftUI

/// 功能页拖拽的动效节奏。指针本身实时跟手，其余胶囊用短弹簧让位。
enum FeatureMotion {
    /// 让位与落位共用一条收敛快、几乎不回弹的弹簧；连续越过槽位时会从当前速度平滑接续。
    static let reorder: Animation = .spring(response: 0.30, dampingFraction: 0.88, blendDuration: 0.16)
    static let lift: Animation = .spring(response: 0.24, dampingFraction: 0.80)
    static let hover: Animation = .easeOut(duration: 0.10)
    static let liftScale: CGFloat = 1.04
    static let leaveDelay: TimeInterval = 0.14
    static let settleDelay: TimeInterval = 0.38
    /// 指针落在槽位中线附近时留一点回差，避免轻微抖动让胶囊来回跳。
    static let slotHysteresis: CGFloat = 5
    static let groupHysteresis: CGFloat = 4
    static let boardSlop: CGFloat = 8
}

/// 统一“未显示”卡片的几何。实际 SwiftUI 网格与拖拽落位计算共用同一组尺寸，避免胶囊伸出卡片。
private enum FeatureLayoutMetrics {
    static let cardWidth: CGFloat = 451
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 10
    static let titleWidth: CGFloat = 48
    static let titleGap: CGFloat = 12
    static let trayColumns = 5
    static let traySpacing: CGFloat = 6
    static let chipHeight: CGFloat = 32
    static let trayGridWidth = cardWidth - horizontalPadding * 2 - titleWidth - titleGap
    static let trayCellWidth = (trayGridWidth - traySpacing * CGFloat(trayColumns - 1)) / CGFloat(trayColumns)
    static let earSpacing: CGFloat = 6
}

/// 独立承载逐帧变化的拖拽残影。只有残影层订阅它，指针移动不会让整页和所有胶囊重绘。
@MainActor
final class FeatureGhostMotion: ObservableObject {
    @Published var frame: CGRect = .zero
    @Published var scale: CGFloat = 1
}

/// 功能页的实时拖拽状态。使用窗口内 DragGesture，不依赖 App 是否在前台。
/// 拖动中的临时排列只驱动设置页里的控件和岛预览，松手才提交到真实顶栏。
@MainActor
final class FeaturesDragState: ObservableObject {
    let ghost = FeatureGhostMotion()
    @Published var dragging: IslandNavItem?
    @Published var hoverGroup: IslandNavGroup?
    @Published var hoverTray = false
    @Published private(set) var previewLeft: [IslandNavItem]?
    @Published private(set) var previewRight: [IslandNavItem]?
    @Published private(set) var isSettling = false
    @Published var frames: [String: CGRect] = [:]
    @Published var hoveredItem: IslandNavItem?
    @Published var hoveringTray = false

    private var grabOffset: CGSize = .zero
    private var originLeft: [IslandNavItem] = []
    private var originRight: [IslandNavItem] = []
    private var restoreWorkItem: DispatchWorkItem?
    private var session = 0
    private var lastBoardGroup: IslandNavGroup?

    static let itemPrefix = "feature.item."
    static let groupPrefix = "feature.group."
    static let trayKey = "feature.tray"

    static func itemKey(_ item: IslandNavItem) -> String { itemPrefix + item.rawValue }
    static func groupKey(_ group: IslandNavGroup) -> String { groupPrefix + group.rawValue }

    func displayedLeft(settings: NavigationSettings) -> [IslandNavItem] {
        previewLeft ?? settings.leftFeatures
    }

    func displayedRight(settings: NavigationSettings) -> [IslandNavItem] {
        previewRight ?? settings.rightFeatures
    }

    func displayedFeatures(in group: IslandNavGroup, settings: NavigationSettings) -> [IslandNavItem] {
        group == .left ? displayedLeft(settings: settings) : displayedRight(settings: settings)
    }

    func displayedAvailable(settings: NavigationSettings) -> [IslandNavItem] {
        let selected = displayedLeft(settings: settings) + displayedRight(settings: settings)
        return IslandNavItem.allCases.filter { $0 != .settings && !selected.contains($0) }
    }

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
        originLeft = settings.leftFeatures
        originRight = settings.rightFeatures
        previewLeft = originLeft
        previewRight = originRight
        self.grabOffset = grabOffset
        lastBoardGroup = nil
        ghost.frame = CGRect(
            x: pointer.x - grabOffset.width,
            y: pointer.y - grabOffset.height,
            width: sourceFrame.width,
            height: sourceFrame.height
        )
        ghost.scale = 1
        dragging = item
        hoveredItem = nil
        hoverGroup = nil
        hoverTray = false
        isSettling = false
        DebugLog.line("feature drag begin \(item.rawValue) at=\(pointer)")
        DispatchQueue.main.async { [weak self] in
            guard let self, self.session == token, self.dragging == item, !self.isSettling else { return }
            withAnimation(FeatureMotion.lift) { self.ghost.scale = FeatureMotion.liftScale }
        }
    }

    func moveGhost(to pointer: CGPoint) {
        guard dragging != nil, !isSettling else { return }
        ghost.frame.origin = CGPoint(
            x: pointer.x - grabOffset.width,
            y: pointer.y - grabOffset.height
        )
    }

    /// 指针每移动一步就更新插入位置；已装载的胶囊在两只耳朵之间实时换位并让出空槽。
    func updateLivePreview(at point: CGPoint, settings: NavigationSettings) {
        guard let dragged = dragging, !isSettling else { return }
        let proposal = arrangement(at: ghostCenter, dragged: dragged)
        let nextGroup = proposal.valid ? proposal.group : nil
        let nextTray = proposal.valid && proposal.tray
            && (originLeft.contains(dragged) || originRight.contains(dragged))
        if hoverGroup != nextGroup { hoverGroup = nextGroup }
        if hoverTray != nextTray { hoverTray = nextTray }

        guard proposal.valid else {
            scheduleRestore()
            return
        }
        cancelRestore()
        if previewLeft != proposal.left || previewRight != proposal.right {
            withAnimation(FeatureMotion.reorder) {
                previewLeft = proposal.left
                previewRight = proposal.right
            }
        }
    }

    func updateHover(item: IslandNavItem, hovering: Bool) {
        // 拖拽中让位置迁移保持安静，不让静止指针下面的胶囊轮流高亮。
        guard dragging == nil, !isSettling else { return }
        if hovering {
            hoveredItem = item
        } else if hoveredItem == item {
            hoveredItem = nil
        }
    }

    func updateTrayHover(_ hovering: Bool) {
        if hoveringTray != hovering { hoveringTray = hovering }
    }

    func finish(at point: CGPoint, settings: NavigationSettings) {
        guard let dragged = dragging, !isSettling else { return }
        cancelRestore()
        let proposal = arrangement(at: ghostCenter, dragged: dragged)
        let finalLeft = proposal.valid ? proposal.left : originLeft
        let finalRight = proposal.valid ? proposal.right : originRight
        let changed = finalLeft != originLeft || finalRight != originRight

        if changed {
            withAnimation(FeatureMotion.reorder) {
                settings.commitPreview(left: finalLeft, right: finalRight)
                previewLeft = finalLeft
                previewRight = finalRight
            }
            DebugLog.line("feature drag \(dragged.rawValue) -> left=\(finalLeft.map(\.rawValue)) right=\(finalRight.map(\.rawValue))")
        } else {
            withAnimation(FeatureMotion.reorder) {
                previewLeft = originLeft
                previewRight = originRight
            }
            DebugLog.line("feature drag cancelled \(dragged.rawValue)")
        }

        let target = slotFrame(for: dragged, left: finalLeft, right: finalRight) ?? ghost.frame
        hoverGroup = nil
        hoverTray = false
        lastBoardGroup = nil
        withAnimation(FeatureMotion.reorder) {
            isSettling = true
            ghost.frame = target
            ghost.scale = 1
        }
        let token = session
        DispatchQueue.main.asyncAfter(deadline: .now() + FeatureMotion.settleDelay) { [weak self] in
            guard let self, self.session == token, self.isSettling else { return }
            self.finishSettling()
        }
    }

    /// 取消拖动或关闭面板：只丢弃设置页的临时排列，真实顶栏和用户设置都未被改动。
    func cancel(settings: NavigationSettings? = nil) {
        cancelRestore()
        session += 1
        previewLeft = nil
        previewRight = nil
        dragging = nil
        hoverGroup = nil
        hoverTray = false
        ghost.scale = 1
        isSettling = false
        grabOffset = .zero
        lastBoardGroup = nil
    }

    private func finishSettling() {
        cancelRestore()
        session += 1
        previewLeft = nil
        previewRight = nil
        dragging = nil
        hoverGroup = nil
        hoverTray = false
        ghost.scale = 1
        isSettling = false
        grabOffset = .zero
        lastBoardGroup = nil
    }

    private var ghostCenter: CGPoint {
        CGPoint(x: ghost.frame.midX, y: ghost.frame.midY)
    }

    private struct Arrangement {
        var valid = false
        var group: IslandNavGroup?
        var tray = false
        var left: [IslandNavItem] = []
        var right: [IslandNavItem] = []
    }

    /// 以拖动开始时的排列为基准、用残影中心计算落点。左耳按左→右、右耳按右→左计数。
    private func arrangement(at point: CGPoint, dragged: IslandNavItem) -> Arrangement {
        let left = originLeft
        let right = originRight
        let wasLoaded = left.contains(dragged) || right.contains(dragged)

        if wasLoaded, let trayFrame = frames[Self.trayKey], trayFrame.contains(point) {
            lastBoardGroup = nil
            return Arrangement(
                valid: true,
                group: nil,
                tray: true,
                left: left.filter { $0 != dragged },
                right: right.filter { $0 != dragged }
            )
        }

        guard let leftFrame = frames[Self.groupKey(.left)],
              let rightFrame = frames[Self.groupKey(.right)] else { return Arrangement() }
        let minY = min(leftFrame.minY, rightFrame.minY)
        let maxY = max(leftFrame.maxY, rightFrame.maxY)
        let boardMinX = leftFrame.minX
        let boardMaxX = rightFrame.maxX
        let slop = FeatureMotion.boardSlop
        guard point.x >= boardMinX - slop, point.x <= boardMaxX + slop,
              point.y >= minY - slop, point.y <= maxY + slop else { return Arrangement() }

        let midpoint = (leftFrame.maxX + rightFrame.minX) / 2
        var group: IslandNavGroup = point.x < midpoint ? .left : .right
        if let previous = lastBoardGroup, previous != group,
           abs(point.x - midpoint) < FeatureMotion.groupHysteresis {
            group = previous
        }
        lastBoardGroup = group
        let frame = group == .left ? leftFrame : rightFrame
        let capacity = group == .left ? NavigationSettings.leftCapacity : NavigationSettings.rightCapacity
        let spacing = FeatureLayoutMetrics.earSpacing
        let slotWidth = (frame.width - spacing * CGFloat(capacity - 1)) / CGFloat(capacity)
        let pitch = slotWidth + spacing
        // 把两只耳朵都投影到“组内序号递增”的坐标轴上：左耳向右递增，右耳向左递增。
        let axis = group == .left ? point.x - frame.minX : frame.maxX - point.x
        let nearest = Int(((axis - slotWidth / 2) / pitch).rounded())
        var rawIndex = min(max(0, nearest), capacity - 1)
        let currentList = group == .left ? (previewLeft ?? left) : (previewRight ?? right)
        if let currentIndex = currentList.firstIndex(of: dragged) {
            let margin = FeatureMotion.slotHysteresis
            if rawIndex > currentIndex {
                let boundary = slotWidth / 2 + (CGFloat(currentIndex) + 0.5) * pitch + margin
                if axis < boundary { rawIndex = currentIndex }
            } else if rawIndex < currentIndex {
                let boundary = slotWidth / 2 + (CGFloat(currentIndex) - 0.5) * pitch - margin
                if axis > boundary { rawIndex = currentIndex }
            }
        }

        if (group == .left ? left : right).contains(dragged) {
            var list = group == .left ? left : right
            guard let from = list.firstIndex(of: dragged) else { return Arrangement() }
            let to = min(max(0, rawIndex), list.count - 1)
            list.remove(at: from)
            list.insert(dragged, at: min(to, list.count))
            return Arrangement(
                valid: true,
                group: group,
                tray: false,
                left: group == .left ? list : left,
                right: group == .right ? list : right
            )
        }

        // 跨耳：有空位直接插入；两只都已满时与落点胶囊换位，不让总数超限。
        var nextLeft = left.filter { $0 != dragged }
        var nextRight = right.filter { $0 != dragged }
        if group == .left {
            if nextLeft.count < NavigationSettings.leftCapacity {
                let to = min(max(0, rawIndex), nextLeft.count)
                nextLeft.insert(dragged, at: to)
            } else {
                let to = min(max(0, rawIndex), NavigationSettings.leftCapacity - 1)
                let displaced = nextLeft[to]
                nextLeft[to] = dragged
                nextRight.append(displaced)
            }
        } else {
            if nextRight.count < NavigationSettings.rightCapacity {
                let to = min(max(0, rawIndex), nextRight.count)
                nextRight.insert(dragged, at: to)
            } else {
                let to = min(max(0, rawIndex), NavigationSettings.rightCapacity - 1)
                let displaced = nextRight[to]
                nextRight[to] = dragged
                nextLeft.append(displaced)
            }
        }
        return Arrangement(valid: true, group: group, tray: false, left: nextLeft, right: nextRight)
    }

    private func slotFrame(
        for item: IslandNavItem,
        left: [IslandNavItem],
        right: [IslandNavItem]
    ) -> CGRect? {
        let spacing = FeatureLayoutMetrics.earSpacing
        if let index = left.firstIndex(of: item), let frame = frames[Self.groupKey(.left)] {
            let width = (frame.width - spacing * CGFloat(NavigationSettings.leftCapacity - 1))
                / CGFloat(NavigationSettings.leftCapacity)
            return CGRect(
                x: frame.minX + CGFloat(index) * (width + spacing),
                y: frame.minY + 23,
                width: width,
                height: 32
            )
        }
        if let index = right.firstIndex(of: item), let frame = frames[Self.groupKey(.right)] {
            let width = (frame.width - spacing * CGFloat(NavigationSettings.rightCapacity - 1))
                / CGFloat(NavigationSettings.rightCapacity)
            // 右耳 canonical 顺序从右往左：index 0 落在最右槽。
            return CGRect(
                x: frame.maxX - width - CGFloat(index) * (width + spacing),
                y: frame.minY + 23,
                width: width,
                height: 32
            )
        }
        let selected = left + right
        let available = IslandNavItem.allCases.filter { $0 != .settings && !selected.contains($0) }
        if let index = available.firstIndex(of: item), let frame = frames[Self.trayKey] {
            let columns = FeatureLayoutMetrics.trayColumns
            let spacing = FeatureLayoutMetrics.traySpacing
            let width = FeatureLayoutMetrics.trayCellWidth
            let rows = (available.count + columns - 1) / columns
            let topInset: CGFloat = rows <= 1 ? 11 : 10
            return CGRect(
                x: frame.minX + FeatureLayoutMetrics.horizontalPadding
                    + FeatureLayoutMetrics.titleWidth + FeatureLayoutMetrics.titleGap
                    + CGFloat(index % columns) * (width + spacing),
                y: frame.minY + topInset + CGFloat(index / columns) * (FeatureLayoutMetrics.chipHeight + spacing),
                width: width,
                height: 32
            )
        }
        return nil
    }

    private func scheduleRestore() {
        guard restoreWorkItem == nil else { return }
        let token = session
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.session == token, !self.isSettling else { return }
            self.restoreWorkItem = nil
            guard self.previewLeft != self.originLeft || self.previewRight != self.originRight else { return }
            withAnimation(FeatureMotion.reorder) {
                self.previewLeft = self.originLeft
                self.previewRight = self.originRight
            }
        }
        restoreWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + FeatureMotion.leaveDelay, execute: work)
    }

    private func cancelRestore() {
        restoreWorkItem?.cancel()
        restoreWorkItem = nil
    }
}

struct FeatureDropFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    func featureFrame(_ key: String) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: FeatureDropFrameKey.self,
                    value: [key: proxy.frame(in: .named("features"))]
                )
            }
        )
    }
}

/// 功能页：导航栏布局、行为开关与快捷控制。所有更改立即生效并持久化。
struct FeaturesSettingsPane: View {
    @ObservedObject var drag: FeaturesDragState
    @ObservedObject var settings: NavigationSettings
    @ObservedObject var islandModel: IslandViewModel
    @ObservedObject private var power = PowerService.shared

    @AppStorage("island.navigation.showBattery") private var showBattery = true
    @AppStorage("island.capsule.lyrics") private var lyricsCapsule = true
    @AppStorage("island.navigation.showLock") private var showLock = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading

            FeaturesNavPreview(
                left: drag.displayedLeft(settings: settings),
                right: drag.displayedRight(settings: settings),
                showBattery: showBattery,
                showLock: showLock,
                locked: islandModel.locked,
                power: power
            )
            .padding(.top, 10)

            layoutBoard
                .padding(.top, 10)
                .highPriorityGesture(featureDragGesture)

            trayCard
                .padding(.top, 8)
                .highPriorityGesture(featureDragGesture)

            featureList
                .padding(.top, 18)

            menuBarBeautyAction

            taskSourceList
                .padding(.top, 18)

            if let error = settings.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(FeaturePalette.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .padding(.horizontal, 2)
            }

            quickControl
                .padding(.top, 18)
        }
        .padding(.leading, 44)
        .padding(.trailing, 44)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(name: "features")
        .onPreferenceChange(FeatureDropFrameKey.self) { frames in
            drag.frames = frames
        }
        .overlay(alignment: .topLeading) {
            if let item = drag.dragging {
                FeaturesDragOverlay(
                    item: item,
                    isSettling: drag.isSettling,
                    ghost: drag.ghost
                )
            }
        }
        .onDisappear { drag.cancel(settings: settings) }
    }

    /// 挂在两只耳朵和未显示卡片上的统一拖拽手势；指针移动直接更新实时预览。
    private var featureDragGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("features"))
            .onChanged { value in
                if drag.dragging == nil {
                    guard let item = draggedItem(at: value.startLocation),
                          let source = drag.frames[FeaturesDragState.itemKey(item)] else { return }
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
                }
                guard drag.dragging != nil else { return }
                drag.moveGhost(to: value.location)
                drag.updateLivePreview(at: value.location, settings: settings)
            }
            .onEnded { value in
                guard drag.dragging != nil else { return }
                drag.moveGhost(to: value.location)
                drag.finish(at: value.location, settings: settings)
            }
    }

    private func draggedItem(at point: CGPoint) -> IslandNavItem? {
        for item in IslandNavItem.allCases where item != .settings {
            if let frame = drag.frames[FeaturesDragState.itemKey(item)], frame.contains(point) {
                return item
            }
        }
        return nil
    }

    private var heading: some View {
        HStack {
            Text("导航栏布局")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FeaturePalette.secondary)
            Spacer(minLength: 0)
            if !settings.isDefaultLayout {
                Button("恢复默认") {
                    drag.cancel(settings: settings)
                    settings.resetLayout()
                }
                .buttonStyle(FeatureResetLinkStyle())
                .accessibilityHint("恢复默认的左右导航排列")
            }
        }
        .frame(height: 16)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(FeaturePalette.secondary)
            .frame(height: 16)
    }

    private var layoutBoard: some View {
        FeaturesLayoutBoard(drag: drag, settings: settings)
    }

    private var trayCard: some View {
        let available = drag.displayedAvailable(settings: settings)
        return HStack(spacing: 12) {
            Text("未显示")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FeaturePalette.secondary)
                .frame(width: 48, alignment: .leading)
            if !available.isEmpty {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(
                            .flexible(minimum: 0, maximum: .infinity),
                            spacing: FeatureLayoutMetrics.traySpacing
                        ),
                        count: FeatureLayoutMetrics.trayColumns
                    ),
                    alignment: .leading,
                    spacing: FeatureLayoutMetrics.traySpacing
                ) {
                    ForEach(available) { item in
                        FeatureChip(
                            item: item,
                            isLoaded: false,
                            drag: drag,
                            settings: settings
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 12)
        .frame(width: FeatureLayoutMetrics.cardWidth, alignment: .leading)
        .frame(minHeight: 54)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(FeaturePalette.cardBorder)
                .frame(height: 1)
        }
        .featureFrame(FeaturesDragState.trayKey)
        .onHover { inside in drag.updateTrayHover(inside) }
    }

    private var featureList: some View {
        VStack(spacing: 0) {
            FeatureToggleRow(
                title: "开机自启",
                isOn: settings.launchAtLogin
            ) {
                settings.setLaunchAtLogin(!settings.launchAtLogin)
            }
            FeatureToggleRow(
                title: "顶栏电量",
                isOn: showBattery
            ) {
                showBattery.toggle()
            }
            .overlay(alignment: .top) { FeatureRowDivider() }
            FeatureToggleRow(
                title: "歌词胶囊",
                isOn: lyricsCapsule
            ) {
                lyricsCapsule.toggle()
            }
            .overlay(alignment: .top) { FeatureRowDivider() }
            FeatureToggleRow(
                title: "锁定快捷键",
                isOn: showLock
            ) {
                showLock.toggle()
            }
            .overlay(alignment: .top) { FeatureRowDivider() }
            FeatureToggleRow(
                title: "AI 进度条",
                isOn: islandModel.taskProgressEnabled
            ) {
                islandModel.setTaskProgressEnabled(!islandModel.taskProgressEnabled)
            }
            .overlay(alignment: .top) { FeatureRowDivider() }
        }
        .frame(width: 451, alignment: .leading)
    }

    private var taskSourceList: some View {
        let apps = AIAppCatalog.installed()
        let enabled = islandModel.enabledTaskSourceIDs
        return VStack(alignment: .leading, spacing: 0) {
            Text("任务胶囊")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FeaturePalette.secondary)
                .padding(.bottom, 6)
            if apps.isEmpty {
                Text("这台电脑还没检测到 AI 客户端")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(FeaturePalette.tertiary)
                    .frame(minHeight: 36, alignment: .leading)
            } else {
                ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                    let on = enabled.isEmpty || enabled.contains(app.id)
                    FeatureToggleRow(
                        title: app.name,
                        isOn: on
                    ) {
                        islandModel.setTaskSource(app.id, enabled: !on)
                    }
                    .overlay(alignment: .top) {
                        if index > 0 { FeatureRowDivider() }
                    }
                }
            }
        }
        .frame(width: 451, alignment: .leading)
    }

    /// 快捷跳到系统“菜单栏控制”，只读定位并用自家提示层圈出音乐软件的开关。
    private var menuBarBeautyAction: some View {
        Button {
            MenuBarBeautifier.shared.openAndHighlight()
        } label: {
            HStack(spacing: 12) {
                Text("美化菜单栏")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(FeaturePalette.text)
                Spacer(minLength: 0)
                Text(">")
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(FeaturePalette.secondary.opacity(0.68))
                    .accessibilityHidden(true)
            }
            .frame(width: 451)
            .frame(minHeight: 48)
            .padding(.vertical, 0)
            .overlay(alignment: .bottom) { FeatureRowDivider() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("美化菜单栏")
        .accessibilityHint("打开系统设置中的菜单栏控制，并提示关闭音乐软件的菜单栏开关")
    }

    private var quickControl: some View {
        let locked = islandModel.locked
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(locked ? "灵动岛已锁定" : "锁定灵动岛")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(FeaturePalette.text)
                Spacer(minLength: 0)
                Button(locked ? "解除锁定" : "锁定") {
                    guard let controller = IslandWindowController.shared else { return }
                    if controller.model.locked {
                        controller.unlockIsland()
                    } else {
                        controller.toggleLockFromNavigation()
                    }
                }
                .buttonStyle(FeatureQuickActionButtonStyle(isLocked: locked))
                .accessibilityHint(locked ? "解除灵动岛锁定" : "立即锁定并收起灵动岛")
            }
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            .overlay(alignment: .bottom) { FeatureRowDivider() }
        }
        .frame(width: 451, alignment: .leading)
        .animation(.easeOut(duration: 0.14), value: locked)
    }
}

// MARK: - 左耳 / 右耳单行布局

/// 设置在导航栏上方的岛顶栏预览。拖动期间只读取临时排列，不会改动真实顶栏。
private struct FeaturesNavPreview: View {
    let left: [IslandNavItem]
    let right: [IslandNavItem]
    let showBattery: Bool
    let showLock: Bool
    let locked: Bool
    @ObservedObject var power: PowerService
    /// 和展开态顶栏对应：普通图标以 12.5pt SF Symbol 绘制，VPN 五格略大。
    private let iconSize: CGFloat = 14

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(left) { item in
                    FeatureSymbol(item: item, size: iconSize, color: Color.white.opacity(0.78))
                }
            }
            .frame(width: 108, height: 28, alignment: .leading)

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                ForEach(Array(right.reversed())) { item in
                    FeatureSymbol(item: item, size: iconSize, color: Color.white.opacity(0.78))
                }
                if showBattery {
                    // 直接复用顶栏的电量环：未插电不显示闪电，插电但已充满同样不显示。
                    RingBattery(
                        value: Double(power.percentage),
                        size: .compact,
                        charging: power.isPluggedIn && !power.isFull,
                        lowPowerMode: power.isLowPowerMode,
                        animateOnAppear: false,
                        showsDigits: false,
                        full: power.isFull
                    )
                    .frame(width: 22, height: 22)
                }
                if showLock {
                    Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .frame(width: iconSize, height: iconSize)
                }
                FeatureSymbol(item: .settings, size: iconSize, color: Color.white.opacity(0.78))
            }
            .frame(width: 108, height: 28, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .frame(width: 451, height: 68)
        .background(Color.black)
        .clipShape(
            CapsuleCornerShape(
                topRadius: IslandMetrics.referenceCollapsedCorner,
                bottomRadius: IslandMetrics.referenceCollapsedCorner
            )
        )
        .shadow(color: Color.black.opacity(0.13), radius: 14, x: 0, y: 5)
        .animation(FeatureMotion.reorder, value: left)
        .animation(FeatureMotion.reorder, value: right)
        .animation(.easeOut(duration: 0.16), value: showBattery)
        .animation(.easeOut(duration: 0.16), value: showLock)
        .animation(.easeOut(duration: 0.16), value: locked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("岛的顶栏实时预览")
    }
}

/// 左耳和右耳共用一条可拖动排序的轨道，胶囊本身就是控件，不再另画一套装饰预览。
private struct FeaturesLayoutBoard: View {
    @ObservedObject var drag: FeaturesDragState
    @ObservedObject var settings: NavigationSettings

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            FeatureEarZone(group: .left, drag: drag, settings: settings)
                .frame(width: 251)
            Rectangle()
                .fill(SettingsPalette.cardBorder)
                .frame(width: 1, height: 24)
                .frame(width: 20, height: 32)
                .accessibilityHidden(true)
            FeatureEarZone(group: .right, drag: drag, settings: settings)
                .frame(width: 160)
        }
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(width: 451, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(FeaturePalette.cardBorder)
                .frame(height: 1)
        }
    }
}

private struct FeatureEarZone: View {
    let group: IslandNavGroup
    @ObservedObject var drag: FeaturesDragState
    @ObservedObject var settings: NavigationSettings

    private var title: String { group == .left ? "左耳" : "右耳" }
    private var capacity: Int {
        group == .left ? NavigationSettings.leftCapacity : NavigationSettings.rightCapacity
    }

    var body: some View {
        let items = drag.displayedFeatures(in: group, settings: settings)
        // 右耳按从右往左编号：canonical 的第一项放在最右槽，空槽排在左侧。
        let visualItems = group == .left ? items : Array(items.reversed())
        let vacancies = max(0, capacity - items.count)
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FeaturePalette.secondary)
                .frame(height: 16, alignment: .leading)
            HStack(spacing: 6) {
                if group == .right {
                    slotPlaceholders(vacancies)
                }
                ForEach(visualItems) { item in
                    FeatureChip(item: item, isLoaded: true, drag: drag, settings: settings)
                        .frame(maxWidth: .infinity)
                }
                if group == .left {
                    slotPlaceholders(vacancies)
                }
            }
            .frame(height: 32)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .featureFrame(FeaturesDragState.groupKey(group))
        .animation(FeatureMotion.reorder, value: items)
    }

    @ViewBuilder
    private func slotPlaceholders(_ count: Int) -> some View {
        ForEach(0..<count, id: \.self) { _ in
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SettingsPalette.placeholderFill)
                .frame(maxWidth: .infinity)
                .frame(height: FeatureLayoutMetrics.chipHeight)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            SettingsPalette.placeholderBorder,
                            style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                        )
                )
                .accessibilityHidden(true)
        }
    }
}

/// 原生界面里的图标与灵动岛使用同一套 SF Symbols；VPN 复用岛内五格图标。
private struct FeatureSymbol: View {
    let item: IslandNavItem
    let size: CGFloat
    let color: Color

    var body: some View {
        Group {
            if item == .vpn {
                VPNGlyph(size: size, opacity: 1, color: color)
            } else {
                Image(systemName: item.icon)
                    .font(.system(size: size * 0.90, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(color)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct FeatureChip: View {
    let item: IslandNavItem
    let isLoaded: Bool
    @ObservedObject var drag: FeaturesDragState
    @ObservedObject var settings: NavigationSettings

    private var isDragged: Bool { drag.dragging == item }
    private var isHovered: Bool { drag.hoveredItem == item }

    private var iconColor: Color {
        if isLoaded || isHovered { return FeaturePalette.text }
        return FeaturePalette.tertiary
    }

    private var labelColor: Color {
        if isLoaded || isHovered { return FeaturePalette.text }
        return FeaturePalette.secondary
    }

    private var fillColor: Color {
        if isLoaded { return isHovered ? SettingsPalette.controlHover : SettingsPalette.controlFill }
        return isHovered ? SettingsPalette.controlHover : SettingsPalette.controlFill.opacity(0.64)
    }

    private var borderColor: Color {
        if isLoaded {
            return isHovered ? SettingsPalette.controlBorder : SettingsPalette.cardBorder
        }
        return isHovered ? SettingsPalette.controlBorder : SettingsPalette.placeholderBorder
    }

    private var borderStyle: StrokeStyle {
        StrokeStyle(lineWidth: 1, dash: isLoaded ? [] : [3, 3])
    }

    var body: some View {
        ZStack {
            chipSurface
                .opacity(isDragged ? 0 : 1)
            if isDragged {
                placeholder
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 32)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .featureFrame(FeaturesDragState.itemKey(item))
        .onHover { inside in drag.updateHover(item: item, hovering: inside) }
        .contextMenu { contextMenu }
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.shortTitle)，\(isLoaded ? "已显示" : "未显示")")
        .accessibilityHint(isLoaded ? "拖动调整顺序，或使用上下文菜单移动" : "拖动到左耳或右耳添加，或使用上下文菜单添加")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            // VoiceOver 的默认操作：已显示的上移一位，未显示的在有容量时加入左耳。
            if isLoaded {
                settings.moveUp(item)
            } else if settings.leftFeatures.count < NavigationSettings.leftCapacity {
                settings.add(item, to: .left)
            } else if settings.rightFeatures.count < NavigationSettings.rightCapacity {
                settings.add(item, to: .right)
            }
        }
        .animation(FeatureMotion.hover, value: isHovered)
        // 拖起与落位都由残影接管。本体的显隐必须同帧切换；若跟着 hover 做淡入淡出，
        // 残影在 0.38 秒后移除，本体还要从透明淡入，落点会闪出一下空槽。
    }

    private var chipSurface: some View {
        HStack(spacing: 4) {
            FeatureSymbol(item: item, size: 14, color: iconColor)
            Text(item.shortTitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(labelColor)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(fillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(borderColor, style: borderStyle)
        )
        .shadow(
            color: isLoaded ? SettingsPalette.hairlineShadow.opacity(isHovered ? 1 : 0.6) : .clear,
            radius: isHovered ? 3 : 1,
            x: 0,
            y: 1
        )
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(SettingsPalette.placeholderFill)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        SettingsPalette.placeholderBorder,
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
            )
            .allowsHitTesting(false)
    }

    private var helpText: String {
        if isLoaded {
            return "拖动排序；拖到另一耳会插位或换位；拖到未显示区可移除"
        }
        return "拖到左耳或右耳加入或替换"
    }

    @ViewBuilder
    private var contextMenu: some View {
        if isLoaded, let group = settings.group(of: item) {
            let index = settings.features(in: group).firstIndex(of: item) ?? 0
            if index > 0 {
                Button("上移") { settings.moveUp(item) }
            }
            if index < settings.features(in: group).count - 1 {
                Button("下移") { settings.moveDown(item) }
            }
            Divider()
            if group == .left {
                Button("移到右耳") { settings.move(item, to: .right) }
                    .disabled(settings.rightFeatures.count >= NavigationSettings.rightCapacity)
            } else {
                Button("移到左耳") { settings.move(item, to: .left) }
                    .disabled(settings.leftFeatures.count >= NavigationSettings.leftCapacity)
            }
            Button("移到未显示") { settings.remove(item) }
        } else if !isLoaded {
            Button("添加到左耳") { settings.add(item, to: .left) }
                .disabled(settings.leftFeatures.count >= NavigationSettings.leftCapacity)
            Button("添加到右耳") { settings.add(item, to: .right) }
                .disabled(settings.rightFeatures.count >= NavigationSettings.rightCapacity)
        }
    }
}

/// 只订阅逐帧残影位置的小视图，把高频重绘限制在这一层。
private struct FeaturesDragOverlay: View {
    let item: IslandNavItem
    let isSettling: Bool
    @ObservedObject var ghost: FeatureGhostMotion

    var body: some View {
        FeaturesDragGhost(item: item)
            .frame(width: ghost.frame.width, height: ghost.frame.height)
            .scaleEffect(ghost.scale)
            .rotationEffect(.degrees(isSettling ? 0 : 1.2))
            .position(x: ghost.frame.midX, y: ghost.frame.midY)
            .allowsHitTesting(false)
    }
}

private struct FeaturesDragGhost: View {
    let item: IslandNavItem

    var body: some View {
        HStack(spacing: 4) {
            FeatureSymbol(item: item, size: 14, color: FeaturePalette.text)
            Text(item.shortTitle)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(FeaturePalette.text)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(SettingsPalette.controlHover)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SettingsPalette.controlBorder, lineWidth: 1)
        )
        .shadow(color: SettingsPalette.shadow, radius: 18, x: 0, y: 10)
        .shadow(color: SettingsPalette.hairlineShadow, radius: 4, x: 0, y: 2)
    }
}

// MARK: - 开关与按钮

private struct FeatureToggleRow: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(FeaturePalette.text)
            Spacer(minLength: 0)
            FeatureSwitch(isOn: isOn, label: title, action: action)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .overlay(alignment: .bottom) { FeatureRowDivider() }
    }
}

private struct FeatureRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(FeaturePalette.cardBorder)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

private struct FeatureSwitch: View {
    let isOn: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // 墨滴开关：改写自 UI Moments（MIT，© 2026 guanmo-ai，https://github.com/guanmo-ai/ui-moments）的 gallery/originals/index.html（#ink-switch）。
            // 设置行里按 0.57 缩到 48×26；开启时蓝色液态从左往右跟着滑钮铺满轨道，关闭时直接收掉，不画水滴。
            InkSwitch(isOn: isOn, accent: FeaturePalette.accent, surface: SettingsPalette.switchKnob, ink: FeaturePalette.accent)
                .frame(width: 48, height: 26)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "开启" : "关闭")
        .accessibilityHint(isOn ? "点按关闭" : "点按开启")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct FeatureResetLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(FeaturePalette.accentText)
            .underline(configuration.isPressed)
            .opacity(configuration.isPressed ? 0.68 : 1)
            .contentShape(Rectangle())
    }
}

private struct FeatureQuickActionButtonStyle: ButtonStyle {
    let isLocked: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isLocked ? FeaturePalette.accentText : FeaturePalette.text)
            .frame(minWidth: 68)
            .frame(height: 32)
            .padding(.horizontal, isLocked ? 0 : 1)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        isLocked
                            ? FeaturePalette.accent.opacity(configuration.isPressed ? 0.15 : 0.075)
                            : (configuration.isPressed ? SettingsPalette.controlFill.opacity(0.72) : SettingsPalette.controlFill)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isLocked
                            ? FeaturePalette.accentText.opacity(0.32)
                            : SettingsPalette.controlBorder,
                        lineWidth: 1
                    )
            )
            .shadow(color: isLocked ? .clear : SettingsPalette.hairlineShadow.opacity(0.6), radius: 1, x: 0, y: 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - Palette

private enum FeaturePalette {
    static let text = SettingsPalette.text
    static let secondary = SettingsPalette.secondaryText
    static let tertiary = SettingsPalette.tertiaryText
    static let accent = SettingsPalette.accent
    static let accentText = SettingsPalette.accentText
    static let card = SettingsPalette.cardFill
    static let cardBorder = SettingsPalette.cardBorder
    static let switchOff = SettingsPalette.switchTrackOff
    static let error = SettingsPalette.error
}
