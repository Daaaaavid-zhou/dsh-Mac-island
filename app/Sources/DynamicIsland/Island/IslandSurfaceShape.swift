import SwiftUI

/// 岛的黑底轮廓：上沿保持贴屏幕顶的旧形状——水平顶边向左右各探出一点，
/// 再用一个小圆肩收到竖直侧边；下面两个角单独做成更饱满的连续圆角。
/// 左右透明边只用来容纳上沿外扩，岛体宽度不变。
struct IslandSurfaceShape: Shape {
    /// 下面两个角的圆角半径。展开态比收起态略大。
    var bottomRadius: CGFloat
    /// 岛体相对窗口左右各内缩的宽度（透明边，不画黑色）。
    var surfaceBleed: CGFloat
    /// 上沿向左右多探出的宽度。只占透明边，不改变岛体。
    var topFlare: CGFloat = 9
    /// 圆肩从屏幕顶收到竖直侧边所需的高度。和横向探出对称，做出苹果式的圆肩。
    var topShoulder: CGFloat = 9

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let bleed = min(surfaceBleed, w / 4)
        let bodyWidth = max(0, w - bleed * 2)
        let br = min(bottomRadius, min(bodyWidth / 2, h / 2))
        let left = bleed
        let right = w - bleed
        // 外扩必须留在窗口内，否则会被窗口边缘裁成直角。
        let flare = min(topFlare, max(0, bleed - 1))
        let shoulder = min(topShoulder, h / 3)
        // 连续圆角比标准圆弧更迟离开侧边，收尾也更平缓。
        let corner = br * 0.78

        var p = Path()
        p.move(to: CGPoint(x: left - flare, y: 0))
        p.addLine(to: CGPoint(x: right + flare, y: 0))
        // 凹圆肩用三次曲线，控制点贴着上沿和侧边，弧度比二次曲线更接近苹果的连续圆角。
        p.addCurve(
            to: CGPoint(x: right, y: shoulder),
            control1: CGPoint(x: right + flare - flare * 0.78, y: 0),
            control2: CGPoint(x: right, y: shoulder - shoulder * 0.78)
        )
        p.addLine(to: CGPoint(x: right, y: h - br))
        p.addCurve(
            to: CGPoint(x: right - br, y: h),
            control1: CGPoint(x: right, y: h - br + corner),
            control2: CGPoint(x: right - br + corner, y: h)
        )
        p.addLine(to: CGPoint(x: left + br, y: h))
        p.addCurve(
            to: CGPoint(x: left, y: h - br),
            control1: CGPoint(x: left + br - corner, y: h),
            control2: CGPoint(x: left, y: h - br + corner)
        )
        p.addLine(to: CGPoint(x: left, y: shoulder))
        p.addCurve(
            to: CGPoint(x: left - flare, y: 0),
            control1: CGPoint(x: left, y: shoulder - shoulder * 0.78),
            control2: CGPoint(x: left - flare + flare * 0.78, y: 0)
        )
        p.closeSubpath()
        return p
    }
}
