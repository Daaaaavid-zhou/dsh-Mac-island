import Foundation

/// 临时开关：固定大窗口 + 单条 progress 驱动的 PoC。
/// 默认关闭，仍走旧的「窗口 frame 跟着动画改尺寸」路径，便于录屏对比。
enum IslandFlags {
    static let fixedPanel = ProcessInfo.processInfo.environment["ISLAND_FIXED_PANEL"] == "1"
    /// 调试：即使系统有歌曲在播，也强制展示「无播放源」空态，方便截图和交互检查。
    static let emptyPreview = ProcessInfo.processInfo.environment["ISLAND_EMPTY_TEST"] == "1"
    /// 调试：允许多个副本并存（对照测试、录屏或隔离 worktree 时显式开启）。
    static let allowMultipleInstances = ProcessInfo.processInfo.environment["ISLAND_ALLOW_MULTIPLE"] == "1"
}
