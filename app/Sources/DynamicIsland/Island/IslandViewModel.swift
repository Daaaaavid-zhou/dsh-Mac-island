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
    /// 下方两角：收起和展开统一 26pt，用连续圆角曲线。
    static let collapsedCorner: CGFloat = 26
    static let expandedCorner: CGFloat = 26
    /// 收起态岛体与下方独立胶囊之间的空隙。
    static let capsuleGap: CGFloat = 8
    /// 独立胶囊的固定高度；比岛体薄一点，非刘海屏不超过岛体高度。
    static let capsuleHeight: CGFloat = 30
    /// 展开 / 收起时长。Hero、展开内容淡入、下方胶囊都跟着同一条 progress 走，
    /// 所以节奏只在这里改；提示条、内容高度这些局部 frame 动画也用它。
    static let motionExpandDuration: TimeInterval = 0.42
    static let motionCollapseDuration: TimeInterval = 0.30
    /// 按目标状态取展开或收起时长。
    static func motionDuration(expanded: Bool) -> TimeInterval {
        expanded ? motionExpandDuration : motionCollapseDuration
    }

}

enum IslandSection: String {
    case media
    case calendar
    case weather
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
    /// DSH 有任务在跑时，收起态的岛向下多长一截，显示任务名与进度。
    @Published var taskActive = false
    /// 除主任务外还有几个任务在跑，用来画折叠虚影与「还有 N 个」。
    @Published var taskExtraCount = 0
    /// 收起态当前轮播到的那条运行中任务。多任务时由窗口控制器定时切换。
    @Published var displayedTask: HarnessTask?
    /// 当前轮播下标，从 0 开始。
    @Published var taskCycleIndex = 0

    /// SwiftUI 画布使用的设计坐标（外层统一 scaleEffect）。
    var designTopInset: CGFloat {
        topInset / max(0.1, screenScale)
    }

    var designNotchWidth: CGFloat {
        notchWidth / max(0.1, screenScale)
    }

    /// 展开态内容区高度：默认矮状；日历展开全部或切到任务时再延伸。
    var contentHeight: CGFloat {
        if section == .camera { return IslandMetrics.cameraHeight }
        if section == .settings { return IslandMetrics.settingsHeight }
        if section == .calendar {
            return agendaExpanded ? IslandMetrics.calendarExpandedHeight : IslandMetrics.expandedHeight
        }
        if section == .tasks { return IslandMetrics.expandedHeight }
        return IslandMetrics.expandedHeight
    }
}
