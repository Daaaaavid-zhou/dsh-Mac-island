import SwiftUI

/// 岛的黑底轮廓：四角统一的连续圆角，贴合 macOS / iOS 的圆角观感。
/// 左右各留一条透明边，岛体宽度不变；顶部不再做外扩圆肩。
struct IslandSurfaceShape: Shape {
    /// 四个角的圆角半径。展开态比收起态略大，视觉上更接近一块完整的圆角面板。
    var cornerRadius: CGFloat
    /// 岛体相对窗口左右各内缩的宽度（透明边，不画黑色）。
    var surfaceBleed: CGFloat

    func path(in rect: CGRect) -> Path {
        let bleed = min(surfaceBleed, rect.width / 4)
        let width = max(0, rect.width - bleed * 2)
        let radius = min(cornerRadius, min(width / 2, rect.height / 2))
        let body = CGRect(x: bleed, y: 0, width: width, height: rect.height)
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: body)
    }
}
