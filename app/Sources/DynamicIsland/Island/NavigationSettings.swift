import SwiftUI
import ServiceManagement

/// 导航栏上可配置的功能项。设置键固定存在，不参与排序和删除。
enum IslandNavItem: String, CaseIterable, Identifiable {
    case media
    case calendar
    case weather
    case notes
    case airdrop
    case tasks
    case camera
    case vpn
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .media: return "媒体播放"
        case .calendar: return "日历日程"
        case .weather: return "天气"
        case .notes: return "备忘录"
        case .airdrop: return "隔空投送"
        case .tasks: return "AI 任务"
        case .camera: return "相机"
        case .vpn: return "VPN"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .media: return "play.rectangle.fill"
        case .calendar: return "calendar"
        case .weather: return "sun.max.fill"
        case .notes: return "note.text"
        case .airdrop: return "dot.radiowaves.left.and.right"
        case .tasks: return "sparkles"
        case .camera: return "camera.fill"
        case .vpn: return "network"
        case .settings: return "gearshape.fill"
        }
    }

    var help: String {
        switch self {
        case .media: return "媒体播放"
        case .calendar: return "日历日程"
        case .weather: return "天气"
        case .notes: return "备忘录标题与事项"
        case .airdrop: return "隔空投送"
        case .tasks: return "AI 任务进度"
        case .camera: return "dsh-camera 取景与拍照"
        case .vpn: return "VPN 与最近节点"
        case .settings: return "灵动岛设置"
        }
    }

    /// 设置页里用的短名，避免按钮把 440pt 的岛撑开。
    var shortTitle: String {
        switch self {
        case .media: return "媒体"
        case .calendar: return "日历"
        case .weather: return "天气"
        case .notes: return "备忘录"
        case .airdrop: return "投送"
        case .tasks: return "任务"
        case .camera: return "相机"
        case .vpn: return "VPN"
        case .settings: return "设置"
        }
    }

    var isSettings: Bool { self == .settings }

    var section: IslandSection? {
        switch self {
        case .media: return .media
        case .calendar: return .calendar
        case .weather: return .weather
        case .notes: return .notes
        case .tasks: return .tasks
        case .camera: return .camera
        case .vpn: return .vpn
        case .airdrop, .settings: return nil
        }
    }
}

/// 导航按钮的左右两组，对应岛顶部导航条的两只耳朵。
enum IslandNavGroup: String {
    case left
    case right
}

/// 导航栏顺序、左右分组、显隐与开机自启。
/// 设置键始终排在最右；左组最多 4 个，右组最多 2 个功能键。
/// 拖到另一只耳朵时按落点插入；目标耳朵已满就和落点按钮换位。
@MainActor
final class NavigationSettings: ObservableObject {
    static let shared = NavigationSettings()
    static let maxItems = 7
    static let leftCapacity = 4
    static let rightCapacity = 2
    static let defaultLeftFeatures: [IslandNavItem] = [.media, .calendar, .weather, .camera]
    static let defaultRightFeatures: [IslandNavItem] = [.tasks, .vpn]

    @Published private(set) var leftFeatures: [IslandNavItem]
    @Published private(set) var rightFeatures: [IslandNavItem]
    @Published private(set) var launchAtLogin: Bool
    @Published private(set) var errorMessage: String?

    private let legacyKey = "island.navigation.items"
    private let leftKey = "island.navigation.left"
    private let rightKey = "island.navigation.right"

    private init() {
        let defaults = UserDefaults.standard
        var left: [IslandNavItem]
        var right: [IslandNavItem]
        if let savedLeft = defaults.array(forKey: leftKey) as? [String],
           let savedRight = defaults.array(forKey: rightKey) as? [String] {
            left = Self.sanitize(savedLeft, capacity: Self.leftCapacity)
            right = Self.sanitize(savedRight, capacity: Self.rightCapacity)
        } else {
            // 兼容 0.5.50 的单行存储：前 3 个进左耳，其余进右耳。
            let saved = (defaults.array(forKey: legacyKey) as? [String]) ?? []
            let loaded = saved.compactMap(IslandNavItem.init(rawValue:))
                .filter { $0 != .settings }
            let unique = Self.unique(loaded)
            left = Array(unique.prefix(Self.leftCapacity))
            right = Array(unique.dropFirst(Self.leftCapacity).prefix(Self.rightCapacity))
        }
        // 两组都丢失时回到默认值，避免导航条只剩设置键。
        if left.isEmpty && right.isEmpty {
            left = [.media, .calendar, .weather]
            right = [.tasks]
        }
        leftFeatures = left
        rightFeatures = right
        // 首次运行默认开启开机自启。只对已安装到 Applications 的包注册，
        // 避免开发期 build/DynamicIsland.app 抢走登录项路径。
        let launchDefaultKey = "island.launchAtLogin.defaultOn"
        if Self.isInstalledBundle, !defaults.bool(forKey: launchDefaultKey) {
            defaults.set(true, forKey: launchDefaultKey)
            if SMAppService.mainApp.status != .enabled {
                do {
                    try SMAppService.mainApp.register()
                } catch {
                    DebugLog.line("default launch at login failed: \(error.localizedDescription)")
                }
            }
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        errorMessage = nil

        // 0.5.60：把 VPN 加进导航；只迁移一次，之后用户移走不会再自动加回。
        let vpnMigratedKey = "island.navigation.vpnMigrated"
        if !defaults.bool(forKey: vpnMigratedKey) {
            defaults.set(true, forKey: vpnMigratedKey)
            if !leftFeatures.contains(.vpn),
               !rightFeatures.contains(.vpn),
               rightFeatures.count < Self.rightCapacity {
                rightFeatures.append(.vpn)
                persist()
            }
        }

        // 0.5.77：把相机加进导航；左耳新增第 4 个位置，不挤占右耳图标。
        let cameraMigratedKey = "island.navigation.cameraMigrated"
        if !defaults.bool(forKey: cameraMigratedKey) {
            defaults.set(true, forKey: cameraMigratedKey)
            if !leftFeatures.contains(.camera), !rightFeatures.contains(.camera), canAdd {
                add(.camera)
            }
        }
    }

    /// 供导航条和设置页统一读取的扁平顺序。
    var items: [IslandNavItem] {
        leftFeatures + rightFeatures + [.settings]
    }

    var leftItems: [IslandNavItem] { leftFeatures }
    var rightItems: [IslandNavItem] { rightFeatures + [.settings] }

    var availableItems: [IslandNavItem] {
        IslandNavItem.allCases.filter { $0 != .settings && !items.contains($0) }
    }

    var canAdd: Bool { items.count < Self.maxItems }

    var isDefaultLayout: Bool {
        leftFeatures == Self.defaultLeftFeatures && rightFeatures == Self.defaultRightFeatures
    }

    func features(in group: IslandNavGroup) -> [IslandNavItem] {
        group == .left ? leftFeatures : rightFeatures
    }

    func group(of item: IslandNavItem) -> IslandNavGroup? {
        if leftFeatures.contains(item) { return .left }
        if rightFeatures.contains(item) { return .right }
        return nil
    }

    func add(_ item: IslandNavItem) {
        guard item != .settings, !items.contains(item), canAdd else { return }
        if leftFeatures.count < Self.leftCapacity {
            leftFeatures.append(item)
        } else if rightFeatures.count < Self.rightCapacity {
            rightFeatures.append(item)
        } else {
            return
        }
        persist()
    }

    /// 拖到某一组的空白位置：只在目标组有空位时加入，不搬动另一组。
    func add(_ item: IslandNavItem, to group: IslandNavGroup) {
        guard item != .settings, !items.contains(item) else { return }
        if self.group(of: item) != nil { return }
        if features(in: group).count < capacity(of: group) {
            if group == .left {
                leftFeatures.append(item)
            } else {
                rightFeatures.append(item)
            }
            persist()
        }
    }

    func remove(_ item: IslandNavItem) {
        guard item != .settings else { return }
        leftFeatures.removeAll { $0 == item }
        rightFeatures.removeAll { $0 == item }
        persist()
    }

    func moveUp(_ item: IslandNavItem) {
        guard let group = group(of: item) else { return }
        var list = features(in: group)
        guard let index = list.firstIndex(of: item), index > 0 else { return }
        list.swapAt(index, index - 1)
        apply(list, in: group)
    }

    func moveDown(_ item: IslandNavItem) {
        guard let group = group(of: item) else { return }
        var list = features(in: group)
        guard let index = list.firstIndex(of: item), index < list.count - 1 else { return }
        list.swapAt(index, index + 1)
        apply(list, in: group)
    }

    /// 设置页拖拽：
    /// - 同组内拖动：插到落点前；
    /// - 跨左右组拖动：目标组没满就插到落点，满了就和落点按钮换位；
    /// - 未选按钮拖到已选按钮上：组已满就原位替换，组没满就插到目标位置；
    /// - 已选按钮拖到未选按钮上：从导航栏移除。
    func drop(_ dragged: IslandNavItem, onto target: IslandNavItem) {
        guard dragged != .settings, target != .settings else { return }

        if !items.contains(target) {
            if group(of: dragged) != nil {
                remove(dragged)
            }
            return
        }

        guard let targetGroup = group(of: target) else { return }

        if let sourceGroup = group(of: dragged) {
            if sourceGroup == targetGroup {
                var list = features(in: sourceGroup)
                guard let from = list.firstIndex(of: dragged),
                      let targetIndex = list.firstIndex(of: target) else { return }
                list.remove(at: from)
                let insert = from < targetIndex ? targetIndex - 1 : targetIndex
                list.insert(dragged, at: min(max(0, insert), list.count))
                apply(list, in: sourceGroup)
                return
            }

            // 跨左右组：目标组没满就插到落点；满了就和落点按钮换位。
            var source = features(in: sourceGroup)
            var destination = features(in: targetGroup)
            guard let from = source.firstIndex(of: dragged),
                  let targetIndex = destination.firstIndex(of: target) else { return }
            if destination.count >= capacity(of: targetGroup) {
                source[from] = target
                destination[targetIndex] = dragged
            } else {
                source.remove(at: from)
                destination.insert(dragged, at: min(targetIndex, destination.count))
            }
            applyBoth(
                left: sourceGroup == .left ? source : destination,
                right: sourceGroup == .right ? source : destination
            )
            return
        }

        // 未装载按钮：落点所在组已满就替换落点，否则插进去。
        var list = features(in: targetGroup)
        guard let targetIndex = list.firstIndex(of: target) else { return }
        if list.count >= capacity(of: targetGroup) {
            list[targetIndex] = dragged
        } else {
            list.insert(dragged, at: min(targetIndex, list.count))
        }
        apply(list, in: targetGroup)
    }

    /// 拖到另一只耳朵的空白位置：移动到目标组末尾。
    func move(_ item: IslandNavItem, to group: IslandNavGroup) {
        guard item != .settings, let source = self.group(of: item), source != group,
              features(in: group).count < capacity(of: group) else { return }
        var sourceList = features(in: source)
        sourceList.removeAll { $0 == item }
        var destination = features(in: group)
        destination.append(item)
        applyBoth(
            left: source == .left ? sourceList : destination,
            right: source == .right ? sourceList : destination
        )
    }

    /// 拖到分组卡片的空白处：已在本组就移到末尾；从另一组或未装载区过来就追加。
    func moveToEnd(_ item: IslandNavItem, in group: IslandNavGroup) {
        guard item != .settings else { return }
        if self.group(of: item) == group {
            var list = features(in: group)
            guard let index = list.firstIndex(of: item) else { return }
            if index != list.count - 1 {
                list.remove(at: index)
                list.append(item)
                apply(list, in: group)
            }
            return
        }
        if self.group(of: item) == nil {
            add(item, to: group)
        } else {
            move(item, to: group)
        }
    }

    func resetLayout() {
        applyBoth(left: Self.defaultLeftFeatures, right: Self.defaultRightFeatures)
    }

    private func capacity(of group: IslandNavGroup) -> Int {
        group == .left ? Self.leftCapacity : Self.rightCapacity
    }

    private func apply(_ list: [IslandNavItem], in group: IslandNavGroup) {
        let clean = Self.unique(list).filter { $0 != .settings }
        if group == .left {
            leftFeatures = Array(clean.prefix(Self.leftCapacity))
        } else {
            rightFeatures = Array(clean.prefix(Self.rightCapacity))
        }
        persist()
    }

    /// 跨组拖动要同时更新两只耳朵，避免两次 persist 之间出现中间态。
    private func applyBoth(left: [IslandNavItem], right: [IslandNavItem]) {
        leftFeatures = Array(Self.unique(left).filter { $0 != .settings }.prefix(Self.leftCapacity))
        rightFeatures = Array(Self.unique(right).filter { $0 != .settings }.prefix(Self.rightCapacity))
        persist()
    }

    /// 拖拽预览回滚：恢复拖动开始前的左右两组，两组都按各自容量清理。
    func restore(left: [IslandNavItem], right: [IslandNavItem]) {
        leftFeatures = Array(Self.unique(left).filter { $0 != .settings }.prefix(Self.leftCapacity))
        rightFeatures = Array(Self.unique(right).filter { $0 != .settings }.prefix(Self.rightCapacity))
        persist()
    }

    /// 拖动中的实时预览：只改内存里的左右分组，不写 UserDefaults。
    /// 松手时由 commitPreview 落盘；取消或面板收起时回到 original 即可。
    func preview(left: [IslandNavItem], right: [IslandNavItem]) {
        let nextLeft = Array(Self.unique(left).prefix(Self.leftCapacity))
        let nextRight = Array(Self.unique(right.filter { !nextLeft.contains($0) }).prefix(Self.rightCapacity))
        if leftFeatures != nextLeft { leftFeatures = nextLeft }
        if rightFeatures != nextRight { rightFeatures = nextRight }
    }

    /// 松手后提交实时预览的最终排列。
    func commitPreview(left: [IslandNavItem], right: [IslandNavItem]) {
        preview(left: left, right: right)
        persist()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            errorMessage = nil
        } catch {
            errorMessage = "开机自启设置失败：\(error.localizedDescription)"
            DebugLog.line("launch at login failed: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// 只有真正的安装位置才默认注册登录项；开发构建不碰用户的登录项。
    private static var isInstalledBundle: Bool {
        let path = Bundle.main.bundlePath
        let homeApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications").path
        return path.hasPrefix("/Applications/") || path.hasPrefix(homeApps + "/")
    }

    private func persist() {
        let defaults = UserDefaults.standard
        let left = leftFeatures.map(\.rawValue)
        let right = rightFeatures.map(\.rawValue)
        defaults.set(left, forKey: leftKey)
        defaults.set(right, forKey: rightKey)
        // 继续写一份旧的扁平键，降级到 0.5.50 时不至于丢掉全部自定义。
        defaults.set(left + right, forKey: legacyKey)
    }

    private static func sanitize(_ raw: [String], capacity: Int) -> [IslandNavItem] {
        let loaded = raw.compactMap(IslandNavItem.init(rawValue:)).filter { $0 != .settings }
        return Array(unique(loaded).prefix(capacity))
    }

    private static func unique(_ list: [IslandNavItem]) -> [IslandNavItem] {
        var result: [IslandNavItem] = []
        for item in list where item != .settings && !result.contains(item) {
            result.append(item)
        }
        return result
    }
}
