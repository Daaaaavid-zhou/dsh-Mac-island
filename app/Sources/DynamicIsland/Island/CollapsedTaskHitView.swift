import AppKit

/// 收起态任务行的首击命中层。
/// 窗口是 nonactivating panel，且指针一进入就会 hover 展开；SwiftUI 的 onTap
/// 往往拿不到这次 mouseDown。这里用 AppKit 子视图直接接住首击。
final class CollapsedTaskHitView: NSView {
    var onTap: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }
}
