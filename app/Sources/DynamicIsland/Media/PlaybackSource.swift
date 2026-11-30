import AppKit

/// 播放源选择器里的一项。
struct PlaybackSource: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: NSImage?
    let isCurrent: Bool
}
