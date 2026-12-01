import SwiftUI

/// 岛的黑底轮廓：按物理刘海的样子做——上沿贴屏幕顶、左右两侧竖直，
/// 只把下面两个角做成外凸圆角。窗口左右各留 surfaceBleed 的透明边，
/// 所以黑色岛体比窗口窄，屏幕在两侧自然露出。
struct IslandSurfaceShape: Shape {
    var bottomRadius: CGFloat
    /// 岛体相对窗口左右各内缩的宽度（透明边，不画黑色）。
    var surfaceBleed: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let bleed = min(surfaceBleed, w / 4)
        let br = min(bottomRadius, min((w - bleed * 2) / 2, h / 2))
        let left = bleed
        let right = w - bleed
        var p = Path()
        p.move(to: CGPoint(x: left, y: 0))
        p.addLine(to: CGPoint(x: right, y: 0))
        p.addLine(to: CGPoint(x: right, y: h - br))
        p.addQuadCurve(
            to: CGPoint(x: right - br, y: h),
            control: CGPoint(x: right, y: h)
        )
        p.addLine(to: CGPoint(x: left + br, y: h))
        p.addQuadCurve(
            to: CGPoint(x: left, y: h - br),
            control: CGPoint(x: left, y: h)
        )
        p.closeSubpath()
        return p
    }
}
