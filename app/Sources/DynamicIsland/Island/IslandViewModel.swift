import Foundation
import SwiftUI

enum IslandMetrics {
    /// 设计稿基准的刘海 / 菜单栏高度。
    static let referenceBarHeight: CGFloat = 37.5
    /// 展开态内容宽度（岛体）。
    static let expandedWidth: CGFloat = 440
    /// 窗口左右比黑色岛体多出的透明边宽度。
    static let surfaceBleed: CGFloat = 10
    /// 窗口顶部留一段透明外延，把系统的圆角遮罩挪到屏幕外；可见内容仍从屏幕顶开始。
    static let surfaceOverhang: CGFloat = 60
    /// 展开态窗口宽度：岛体 + 左右外扩。
    static let expandedWindowWidth: CGFloat = expandedWidth + surfaceBleed * 2
    /// 展开态内容区默认高度（不含刘海 inset）：媒体和天气保持矮状。
    static let expandedHeight: CGFloat = 126
    /// 收起态提示条的内容高度（不含刘海 inset）。
    static let noticeHeight: CGFloat = 56
    /// 设置页内容区高度：和媒体 / 天气一样保持矮态。
    static let settingsHeight: CGFloat = 126
    /// 日历展开全部日程后的内容区高度。
    static let calendarExpandedHeight: CGFloat = 160
    /// 相机取景面板的内容区高度。
    static let cameraHeight: CGFloat = 184
    /// 收起态在刘海两侧多出来的总宽度（左边封面，右边音波）。
    static let collapsedExtraWidth: CGFloat = 92
    /// 收起态底部有任务进度条时的高度（刘海 38 + 任务名一行 + 进度条）。
    static let collapsedTaskHeight: CGFloat = 64
    /// 多个任务时再多留一点，给标题行后面的折叠虚影露出层叠边缘。
    static let collapsedTaskStackHeight: CGFloat = 72
    /// 下方两角的设计半径上限：展开态与提示条用 26pt。收起态受菜单栏高度限制，
    /// 基准屏（1710pt 宽）有效半径为 referenceCollapsedCorner = 18.75pt，见 IslandViewModel.collapsedCornerRadius。
    static let collapsedCorner: CGFloat = 26
    static let expandedCorner: CGFloat = 26
    /// 基准屏收起态实际生效的设计底角半径：26 被菜单栏高度的一半夹取后的 18.75。
    /// 其他屏幕以它为基准随 screenScale 等比缩放，不再直接拿未夹取的 collapsedCorner 参与收起态缩放。
    static let referenceCollapsedCorner: CGFloat = min(collapsedCorner, referenceBarHeight / 2)
    /// 收起态岛体与下方独立胶囊之间的空隙。
    static let capsuleGap: CGFloat = 8
    /// 独立胶囊的固定高度；比岛体薄一点，非刘海屏不超过岛体高度。
    static let capsuleHeight: CGFloat = 30
    /// 展开 / 收起时长。Hero、展开内容淡入、下方胶囊都跟着同一条 progress 走，
    /// 所以节奏只在这里改；提示条、内容高度这些局部 frame 动画也用它。
    static let motionExpandDuration: TimeInterval = 0.42
    static let motionCollapseDuration: TimeInterval = 0.30
    /// 锁屏回到桌面时，收起态从刘海宽度向左右展开的时长。
    static let arrivalRevealDuration: TimeInterval = 0.60
    /// 锁屏时收起态向屏幕最上方收回的时长。
    static let arrivalRetreatDuration: TimeInterval = 0.38
    /// 按目标状态取展开或收起时长。
    static func motionDuration(expanded: Bool) -> TimeInterval {
        expanded ? motionExpandDuration : motionCollapseDuration
    }

}

enum IslandSection: String {
    case media
    case calendar
    case weather
    /// 官方备忘录的岛内快速查看与勾选。
    case notes
    /// 导航最右侧：DSH 正在跑的任务与进度。
    case tasks
    /// 系统 VPN 最近节点。
    case vpn
    /// 岛内 dsh-camera 取景与快门。
    case camera
    /// 岛内设置页。
    case settings
}

/// 岛内提示的类型：任务完成 / 充电到设定容量。
enum IslandNoticeKind: Equatable {
    case task
    case charge
}

/// 任务完成或充电提醒：显示在岛内部，不再另开一个系统窗口。
struct IslandNotice: Equatable {
    let title: String
    /// 完成时间，用来在同名会话里挑最近活跃的那一行。
    let lastActive: Date
    /// 完成的任务来自哪个 AI 软件，点击提示时按来源打开。
    let source: HarnessTaskSource
    let kind: IslandNoticeKind

    init(
        title: String,
        lastActive: Date,
        source: HarnessTaskSource = .dsh,
        kind: IslandNoticeKind = .task
    ) {
        self.title = title
        self.lastActive = lastActive
        self.source = source
        self.kind = kind
    }
}

final class IslandViewModel: ObservableObject {
    static let taskProgressDefaultsKey = "island.task.showProgress"
    /// 未勾选的 AI 不进任务页和收起进度条。空数组表示还没选过，默认全开。
    static let taskSourceDefaultsKey = "island.task.sources"

    @Published var expanded = false
    /// 展开 / 收起过渡进行中：内容仍留在视图树里，等同一 progress 走到端点再移除。
    @Published var motionActive = false
    /// 顶部导航当前选中的分区：媒体播放 / 日历日程。
    @Published var section: IslandSection = .media
    /// 日历右栏是否展开全部日程；展开时窗口跟着变高。
    @Published var agendaExpanded = false
    @Published var topInset: CGFloat = 0
    /// 刘海宽度，收起态内容要绕开中间被遮住的部分。
    @Published var notchWidth: CGFloat = 208
    /// 当前屏幕相对 1710pt 设计稿的等比缩放系数。
    @Published var screenScale: CGFloat = 1
    /// 有文件悬停在岛上（显示投放提示）。
    @Published var dropActive = false
    @Published var dropCount = 0
    /// 点开封面后，把最近用过的播放源横向排出来。
    @Published var sourcePickerOpen = false
    /// 有值的时候岛里显示一条任务完成提示，窗口会临时变高一点。
    @Published var notice: IslandNotice?
    /// 消息通知队列：有消息时岛体临时铺成一列卡片，直到自动消失或用户关闭。
    @Published var notificationVisible = false
    @Published var notificationGroups: [IslandNotificationGroup] = []
    /// 点击后整个队列展开，展开期间不自动消失。
    @Published var notificationExpanded = false
    /// DSH 有任务在跑时，收起态的岛向下多长一截，显示任务名与进度。
    @Published var taskActive = false
    /// 「AI 进度条」开关：只控制收起态的任务进度、叠层与完成提示，不影响后台采集和展开后的任务页。
    @Published var taskProgressEnabled: Bool
    /// 勾选后才出现在任务页和收起进度条。空集合表示尚未选择，按全部来源处理。
    @Published var enabledTaskSourceIDs: Set<String>
    /// 除主任务外还有几个任务在跑，用来画折叠虚影与「还有 N 个」。
    @Published var taskExtraCount = 0
    /// 收起态当前轮播到的那条运行中任务。多任务时由窗口控制器定时切换。
    @Published var displayedTask: HarnessTask?
    /// 当前轮播下标，从 0 开始。
    @Published var taskCycleIndex = 0
    /// 顶栏锁定：锁定后收起态不接受悬停展开，双击或双指点击才显示「解除锁定」。
    /// 只保存在当前运行进程里，重启后恢复为未锁定。
    @Published var locked = false
    /// 锁定收起态下已经通过双击 / 双指点击唤出解除锁定入口。
    @Published var unlockPromptVisible = false

    private var taskProgressDefaultsObserver: NSObjectProtocol?

    init() {
        let defaults = UserDefaults.standard
        let key = Self.taskProgressDefaultsKey
        taskProgressEnabled = (defaults.object(forKey: key) as? Bool) ?? true
        enabledTaskSourceIDs = Set(defaults.stringArray(forKey: Self.taskSourceDefaultsKey) ?? [])
        taskProgressDefaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let enabled = (UserDefaults.standard.object(forKey: key) as? Bool) ?? true
            if self.taskProgressEnabled != enabled {
                self.taskProgressEnabled = enabled
            }
        }
    }

    deinit {
        if let taskProgressDefaultsObserver {
            NotificationCenter.default.removeObserver(taskProgressDefaultsObserver)
        }
    }

    /// 收起态此刻是否应该展示 AI 任务内容（入口位置不参与判断）。
    var showsCollapsedTasks: Bool {
        taskProgressEnabled && taskActive
    }

    /// 开关即时生效：视图订阅这个属性，控制器读取当前任务列表恢复/收起进度。
    func isTaskSourceEnabled(_ id: String) -> Bool {
        enabledTaskSourceIDs.isEmpty || enabledTaskSourceIDs.contains(id)
    }

    func setTaskSource(_ id: String, enabled: Bool) {
        var next = enabledTaskSourceIDs
        if next.isEmpty {
            next = Set(AIAppCatalog.installed().map(\.id))
        }
        if enabled {
            next.insert(id)
        } else {
            next.remove(id)
        }
        // 空集合表示「还没选过，全部显示」。全部关掉时留一个哨兵，避免重启后被当成全开。
        if next.isEmpty {
            next = ["__none__"]
        }
        enabledTaskSourceIDs = next
        UserDefaults.standard.set(Array(next).sorted(), forKey: Self.taskSourceDefaultsKey)
    }

    func setTaskProgressEnabled(_ enabled: Bool) {
        if taskProgressEnabled != enabled {
            taskProgressEnabled = enabled
        }
        UserDefaults.standard.set(enabled, forKey: Self.taskProgressDefaultsKey)
    }

    /// SwiftUI 画布使用的设计坐标（外层统一 scaleEffect）。
    var designTopInset: CGFloat {
        topInset / max(0.1, screenScale)
    }

    var designNotchWidth: CGFloat {
        notchWidth / max(0.1, screenScale)
    }

    /// 收起态岛体的有效底角半径（设计坐标，最终随画布乘 screenScale 得到物理 pt）。
    /// 以基准屏实际生效的 18.75 为缩放起点：小屏随画布缩到 18.75×s，大屏 / 较高刘海屏再由
    /// designTopInset / 2 限制，不超过岛体物理高度的一半。普通与 AI 任务收起态共用同一个值，
    /// 任务态只是向下加高岛体，底角不会变方，也不会在不同机器上停在同一个物理半径。
    var collapsedCornerRadius: CGFloat {
        min(IslandMetrics.referenceCollapsedCorner, designTopInset / 2)
    }

    /// 展开态内容区高度：默认矮状；日历展开全部或切到任务时再延伸。
    @MainActor
    var contentHeight: CGFloat {
        if notificationVisible { return notificationStackHeight }
        if section == .camera { return IslandMetrics.cameraHeight }
        if section == .settings { return IslandMetrics.settingsHeight }
        if section == .calendar {
            return agendaExpanded ? IslandMetrics.calendarExpandedHeight : IslandMetrics.expandedHeight
        }
        if section == .tasks { return IslandMetrics.expandedHeight }
        if section == .notes {
            let notes = NotesService.shared
            return NotesLayout.panelHeight(
                status: notes.status,
                notes: notes.notesForLayout,
                hasAnyNotes: !notes.notes.isEmpty || notes.hasRemindersFolder,
                selectedNoteID: notes.selectedNoteID,
                editingTitle: notes.editingTitle,
                editingItems: notes.editingItems,
                isCreating: notes.isCreating,
                errorMessage: notes.errorMessage,
                appearance: IslandAppearanceSettings.shared.current
            )
        }
        return IslandMetrics.expandedHeight
    }

    // MARK: - 通知队列尺寸

    /// 同一应用还有后续消息时，每层叠影多露出的高度（最多露两层）。
    static let notificationPeekHeight: CGFloat = 7

    static func notificationPeekCount(for count: Int) -> Int {
        min(2, max(0, count - 1))
    }

    /// 收起时每组的槽位：卡片高度跟着最新一条的标题、正文行数走，其余消息只露叠层边缘。
    static func notificationCollapsedSlotHeight(
        for group: IslandNotificationGroup,
        appearance: IslandAppearanceSnapshot
    ) -> CGFloat {
        let message = group.messages.first
        let card = message.map { IslandNotificationMetrics.collapsedHeight(for: $0, appearance: appearance) } ?? 88
        return card + CGFloat(notificationPeekCount(for: group.messages.count)) * notificationPeekHeight
    }

    /// 展开时每组保留自己的卡片边界：组头 + 每条独立一行；每行按自己的文字行数伸缩。
    static func notificationExpandedSlotHeight(
        for group: IslandNotificationGroup,
        appearance: IslandAppearanceSnapshot
    ) -> CGFloat {
        let count = group.messages.count
        guard count > 0 else { return 126 }
        let rows = group.messages.reduce(CGFloat(0)) {
            $0 + IslandNotificationMetrics.expandedRowHeight(for: $1, appearance: appearance)
        }
        let gaps = CGFloat(count - 1) * IslandNotificationMetrics.expandedRowGap
        return IslandNotificationMetrics.expandedHeaderBlock + rows + gaps
    }

    /// 不同应用各占一个槽位，向下顺次排列；卡片和窗口外框都按内容实际高度收放。
    var notificationStackHeight: CGFloat {
        let groups = notificationGroups
        guard !groups.isEmpty else { return 126 }
        let appearance = MainActor.assumeIsolated { IslandAppearanceSettings.shared.current }
        if notificationExpanded {
            return groups.reduce(0) { $0 + Self.notificationExpandedSlotHeight(for: $1, appearance: appearance) }
        }
        return groups.reduce(0) { $0 + Self.notificationCollapsedSlotHeight(for: $1, appearance: appearance) }
    }
}
