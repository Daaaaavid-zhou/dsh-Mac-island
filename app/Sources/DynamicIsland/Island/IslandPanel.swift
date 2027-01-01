import AppKit

/// 无边框浮层面板：常驻所有 Space、可覆盖全屏窗口、位于菜单栏之上。
final class IslandPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
        animationBehavior = .none
    }

    // 新建日程或编辑备忘录时输入框需要键盘焦点；其余时间保持不抢焦点。
    override var canBecomeKey: Bool {
        CalendarService.shared.isComposing || NotesService.shared.isEditingText
    }
    override var canBecomeMain: Bool { false }
}
