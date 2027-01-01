import AppKit

/// 计算灵动岛在目标屏幕上的落点。有刘海的屏幕以刘海为锚点，否则退化为菜单栏下方。
enum ScreenGeometry {
    /// 设计稿基准屏宽：MacBook Air 13.6（1710pt）。
    static let referenceScreenWidth: CGFloat = 1710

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

    /// 无刘海屏没有物理刘海，不能让岛退化成 92×24 的小胶囊。
    /// 宽度仍用设计稿兜底；高度跟这台 Mac 的菜单栏走。
    private static let fallbackNotchWidth: CGFloat = 208
    /// 读不到菜单栏时的兜底，和设计稿刘海高一致。
    private static let fallbackBarHeight: CGFloat = 37.5

    /// 菜单栏高度。有刘海时 safeArea 比菜单栏矮约 0.5pt，收起态要贴齐菜单栏底边。
    static func barHeight(_ screen: NSScreen) -> CGFloat {
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        if menuBar > 20 { return menuBar }
        if screen.safeAreaInsets.top > 0 { return screen.safeAreaInsets.top }
        return fallbackBarHeight
    }

    /// 布局用的刘海宽度。无刘海屏返回设计稿宽度，收起态仍是 300pt 的岛。
    static func layoutNotchWidth(_ screen: NSScreen) -> CGFloat {
        notchWidth(screen) ?? fallbackNotchWidth * layoutScale(screen)
    }

    /// 不同尺寸 MacBook 的等比缩放系数。
    /// 以 1710pt 宽屏幕为 1.0，按屏宽线性缩放，并在合理范围内兜底。
    static func layoutScale(_ screen: NSScreen) -> CGFloat {
        if let raw = ProcessInfo.processInfo.environment["ISLAND_LAYOUT_SCALE"],
           let override = Double(raw), override > 0 {
            return min(1.25, max(0.72, CGFloat(override)))
        }
        let ratio = screen.frame.width / referenceScreenWidth
        return min(1.25, max(0.72, ratio))
    }

    /// 收起态面板：贴着屏幕顶部居中，宽度略大于刘海。
    static func collapsedFrame(screen: NSScreen, extraWidth: CGFloat = 80, height: CGFloat? = nil, topOverhang: CGFloat = 0) -> CGRect {
        let h = height ?? barHeight(screen)
        let w = layoutNotchWidth(screen) + extraWidth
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
