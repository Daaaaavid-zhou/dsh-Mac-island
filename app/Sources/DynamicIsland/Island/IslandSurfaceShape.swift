import SwiftUI

/// 岛的黑底轮廓：下沿两个外凸圆角；上沿贴屏幕顶，左右各有一个很小的外扩圆肩，
/// 让竖直侧边不是从屏幕边缘生硬地开始。外扩只占用窗口的透明边，岛体宽度不变。
struct IslandSurfaceShape: Shape {
    var bottomRadius: CGFloat
    /// 岛体相对窗口左右各内缩的宽度（透明边，不画黑色）。
    var surfaceBleed: CGFloat
    /// 上沿向左右多探出的宽度。只占透明边，不改变岛体。
    var topFlare: CGFloat = 7
    /// 圆肩从屏幕顶收到竖直侧边所需的高度。
    var topShoulder: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let bleed = min(surfaceBleed, w / 4)
        let br = min(bottomRadius, min((w - bleed * 2) / 2, h / 2))
        let left = bleed
        let right = w - bleed
        // 外扩必须留在窗口内，否则会被窗口边缘裁成直角。
        let flare = min(topFlare, max(0, bleed - 1))
        let shoulder = min(topShoulder, h / 3)
        var p = Path()
        p.move(to: CGPoint(x: left - flare, y: 0))
        p.addLine(to: CGPoint(x: right + flare, y: 0))
        p.addQuadCurve(
            to: CGPoint(x: right, y: shoulder),
            control: CGPoint(x: right, y: 0)
        )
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
        p.addLine(to: CGPoint(x: left, y: shoulder))
        p.addQuadCurve(
            to: CGPoint(x: left - flare, y: 0),
            control: CGPoint(x: left, y: 0)
        )
        p.closeSubpath()
        return p
    }
}
