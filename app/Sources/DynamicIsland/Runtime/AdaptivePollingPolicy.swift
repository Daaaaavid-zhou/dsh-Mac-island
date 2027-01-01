import Foundation

/// 可见面板的兜底轮询节奏：刚有变化时保持灵敏，连续无变化就逐步拉长间隔。
/// 真正的“关闭面板即停”由各服务自己的 start/stop 负责，这个类型只管稳定运行时的退避。
struct AdaptivePollingPolicy: Equatable {
    let initialDelay: TimeInterval
    let maximumDelay: TimeInterval

    private(set) var unchangedRounds = 0

    init(initialDelay: TimeInterval = 0.8, maximumDelay: TimeInterval = 4) {
        self.initialDelay = max(0.05, initialDelay)
        self.maximumDelay = max(self.initialDelay, maximumDelay)
    }

    var nextDelay: TimeInterval {
        min(maximumDelay, initialDelay * pow(2, Double(min(unchangedRounds, 8))))
    }

    /// 返回本次刷新后下一轮应等待的时间。内容有变化就立刻回到最快节奏。
    @discardableResult
    mutating func record(changed: Bool) -> TimeInterval {
        unchangedRounds = changed ? 0 : min(unchangedRounds + 1, 8)
        return nextDelay
    }

    mutating func reset() {
        unchangedRounds = 0
    }
}
