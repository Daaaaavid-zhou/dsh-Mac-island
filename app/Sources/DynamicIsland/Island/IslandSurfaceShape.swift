import SwiftUI

/// 岛的黑色底：上沿贴满屏幕顶，左右各向外多出一点，像从屏幕边缘垂下来；
/// 下方用反向凹曲线收回到岛体宽度，下面两个角是外凸圆角。
struct IslandSurfaceShape: Shape {
    var bottomRadius: CGFloat
    /// 顶部向左右多出的宽度，也是岛体相对窗口内缩的宽度。
    var surfaceBleed: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let br = min(bottomRadius, min(w / 2, h / 2))
        let bleed = min(surfaceBleed, min(w / 4, h / 3))
        // 凹曲线从顶边落到岛体侧边所需的高度
        let neck = min(bleed * 2, max(0, h - br - 1))
        var p = Path()
        // 上沿贴满屏幕顶
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: w, y: 0))

        // 右侧反向圆角：从顶边向内收到岛体侧边，曲线凹向岛体
        p.addQuadCurve(
            to: CGPoint(x: w - bleed, y: neck),
            control: CGPoint(x: w - bleed, y: 0)
        )
        p.addLine(to: CGPoint(x: w - bleed, y: h - br))
        p.addQuadCurve(
            to: CGPoint(x: w - bleed - br, y: h),
            control: CGPoint(x: w - bleed, y: h)
        )

        p.addLine(to: CGPoint(x: bleed + br, y: h))
        p.addQuadCurve(
            to: CGPoint(x: bleed, y: h - br),
            control: CGPoint(x: bleed, y: h)
        )

        p.addLine(to: CGPoint(x: bleed, y: neck))
        // 左侧反向圆角
        p.addQuadCurve(
            to: CGPoint(x: 0, y: 0),
            control: CGPoint(x: bleed, y: 0)
        )
        p.closeSubpath()
        return p
    }
}
