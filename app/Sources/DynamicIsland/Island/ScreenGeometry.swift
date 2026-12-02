import AppKit

/// 计算灵动岛在目标屏幕上的落点。有刘海的屏幕以刘海为锚点，否则退化为菜单栏下方。
enum ScreenGeometry {
    static func targetScreen() -> NSScreen {
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.main ?? NSScreen.screens.first!
    }

    /// 刘海宽度（pt）。非刘海屏返回 nil。
    static func notchWidth(_ screen: NSScreen) -> CGFloat? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else { return nil }
        let width = screen.frame.width - left.width - right.width
        return width > 40 ? width : nil
    }

    /// 菜单栏（刘海）高度。
    static func barHeight(_ screen: NSScreen) -> CGFloat {
        let inset = screen.safeAreaInsets.top
        return inset > 0 ? inset : 24
    }

    /// 收起态面板：贴着屏幕顶部居中，宽度略大于刘海。
    static func collapsedFrame(screen: NSScreen, extraWidth: CGFloat = 80, height: CGFloat? = nil, topOverhang: CGFloat = 0) -> CGRect {
        let h = height ?? barHeight(screen)
        let w = (notchWidth(screen) ?? 0) + extraWidth
        return CGRect(x: screen.frame.midX - w / 2, y: screen.frame.maxY - h, width: w, height: h + topOverhang).integral
    }

    /// 展开态面板：保持顶部同一基线，向下长高。
    static func expandedFrame(screen: NSScreen, width: CGFloat, height: CGFloat, topOverhang: CGFloat = 0) -> CGRect {
        CGRect(
            x: screen.frame.midX - width / 2,
            y: screen.frame.maxY - height,
            width: width,
            height: height + topOverhang
        ).integral
    }
}
