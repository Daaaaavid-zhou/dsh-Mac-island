import AppKit
import SwiftUI

/// 非激活面板默认吞掉第一次点击；这里让 SwiftUI 内容也能在首击时收到事件。
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
