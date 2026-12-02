import SwiftUI
import ServiceManagement

/// 导航栏上可配置的功能项。设置键固定存在，不参与排序和删除。
enum IslandNavItem: String, CaseIterable, Identifiable {
    case media
    case calendar
    case weather
    case airdrop
    case tasks
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .media: return "媒体播放"
        case .calendar: return "日历日程"
        case .weather: return "天气"
        case .airdrop: return "隔空投送"
        case .tasks: return "AI 任务"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .media: return "play.rectangle.fill"
        case .calendar: return "calendar"
        case .weather: return "sun.max.fill"
        case .airdrop: return "dot.radiowaves.left.and.right"
        case .tasks: return "sparkles"
        case .settings: return "gearshape.fill"
        }
    }

    var help: String {
        switch self {
        case .media: return "媒体播放"
        case .calendar: return "日历日程"
        case .weather: return "天气"
        case .airdrop: return "隔空投送"
        case .tasks: return "AI 任务进度"
        case .settings: return "灵动岛设置"
        }
    }

    /// 设置页一行里用的短名，避免六个按钮把 440pt 的岛撑开。
    var shortTitle: String {
        switch self {
        case .media: return "媒体"
        case .calendar: return "日历"
        case .weather: return "天气"
        case .airdrop: return "投送"
        case .tasks: return "任务"
        case .settings: return "设置"
        }
    }

    var isSettings: Bool { self == .settings }

    var section: IslandSection? {
        switch self {
        case .media: return .media
        case .calendar: return .calendar
        case .weather: return .weather
        case .tasks: return .tasks
        case .airdrop, .settings: return nil
        }
    }
}

/// 导航栏顺序、显隐与开机自启。设置键始终排在最后，最多 5 个（含设置）。
@MainActor
final class NavigationSettings: ObservableObject {
    static let shared = NavigationSettings()
    static let maxItems = 5

    @Published private(set) var items: [IslandNavItem]
    @Published private(set) var launchAtLogin: Bool
    @Published private(set) var errorMessage: String?

    private let storageKey = "island.navigation.items"

    private init() {
        let saved = (UserDefaults.standard.array(forKey: storageKey) as? [String]) ?? []
        var loaded = saved.compactMap(IslandNavItem.init(rawValue:))
        loaded.removeAll { $0 == .settings }
        loaded = Array(loaded.prefix(Self.maxItems - 1))
        if loaded.isEmpty {
            loaded = [.media, .calendar, .weather, .tasks]
        }
        items = loaded + [.settings]
        launchAtLogin = SMAppService.mainApp.status == .enabled
        errorMessage = nil
    }

    var leftItems: [IslandNavItem] {
        Array(items.filter { !$0.isSettings }.prefix(3))
    }

    var rightItems: [IslandNavItem] {
        Array(items.filter { !$0.isSettings }.dropFirst(3)) + [.settings]
    }

    var availableItems: [IslandNavItem] {
        IslandNavItem.allCases.filter { $0 != .settings && !items.contains($0) }
    }

    var canAdd: Bool { items.count < Self.maxItems }

    func add(_ item: IslandNavItem) {
        guard item != .settings, !items.contains(item), canAdd else { return }
        items.insert(item, at: max(0, items.count - 1))
        persist()
    }

    func remove(_ item: IslandNavItem) {
        guard item != .settings else { return }
        items.removeAll { $0 == item }
        persist()
    }

    func moveUp(_ item: IslandNavItem) {
        guard item != .settings,
              let index = items.firstIndex(of: item),
              index > 0 else { return }
        items.swapAt(index, index - 1)
        persist()
    }

    func moveDown(_ item: IslandNavItem) {
        guard item != .settings,
              let index = items.firstIndex(of: item),
              index < items.count - 2 else { return }
        items.swapAt(index, index + 1)
        persist()
    }

    /// 设置页的一行拖拽：
    /// - 已选拖到已选：调整顺序；
    /// - 未选拖到已选：插入；导航栏已满时直接替换目标；
    /// - 已选拖到未选：从导航栏移除。
    func drop(_ dragged: IslandNavItem, onto target: IslandNavItem) {
        guard dragged != .settings, target != .settings else { return }

        var features = items.filter { !$0.isSettings }
        let wasSelected = features.contains(dragged)

        guard let targetIndex = features.firstIndex(of: target) else {
            // 落在未选按钮上：把已选按钮拖出去，等于移除。
            if wasSelected {
                features.removeAll { $0 == dragged }
                apply(features)
            }
            return
        }

        if wasSelected {
            guard let from = features.firstIndex(of: dragged) else { return }
            features.remove(at: from)
            var insert = targetIndex
            if from < targetIndex { insert -= 1 }
            insert = min(max(0, insert), features.count)
            features.insert(dragged, at: insert)
        } else if features.count >= Self.maxItems - 1 {
            // 已经 5 个（4 个功能 + 设置），用新按钮顶掉落点那一个。
            features[targetIndex] = dragged
        } else {
            features.insert(dragged, at: min(targetIndex, features.count))
        }

        apply(features)
    }

    private func apply(_ features: [IslandNavItem]) {
        var unique: [IslandNavItem] = []
        for item in features where item != .settings && !unique.contains(item) {
            unique.append(item)
        }
        items = Array(unique.prefix(Self.maxItems - 1)) + [.settings]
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

    private func persist() {
        let raw = items.filter { !$0.isSettings }.map(\.rawValue)
        UserDefaults.standard.set(raw, forKey: storageKey)
    }
}
