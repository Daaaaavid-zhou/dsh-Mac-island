import Foundation

/// 动效语义常量。只收敛本次核对的路径，不要求所有动画使用相同时长。
enum IslandMotion {
    /// 充电只做一次电量弧扫弧；之后只保留已接入电源的状态与液态背景。
    static let chargeSweepDuration: TimeInterval = 0.85
    static let chargeSweepFrameNanoseconds: UInt64 = 33_000_000
    static let chargeSweepDelayNanoseconds: UInt64 = 100_000_000
}
