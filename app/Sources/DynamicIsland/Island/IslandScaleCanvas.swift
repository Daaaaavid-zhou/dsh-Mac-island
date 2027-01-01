import SwiftUI

/// 在不同尺寸的 MacBook 上按等比缩放整个灵动岛画布。
/// 内部按 1710pt 设计稿尺寸布局，外层统一缩放，保证文字、圆角和间距的比例一致。
struct ScaledCanvas<Content: View>: View {
    let scale: CGFloat
    let content: (GeometryProxy) -> Content

    init(scale: CGFloat, @ViewBuilder content: @escaping (GeometryProxy) -> Content) {
        self.scale = scale
        self.content = content
    }

    var body: some View {
        GeometryReader { outer in
            let s = max(0.1, scale)
            GeometryReader { inner in
                content(inner)
            }
            .frame(width: outer.size.width / s, height: outer.size.height / s)
            .scaleEffect(s, anchor: .top)
            .frame(width: outer.size.width, height: outer.size.height, alignment: .top)
        }
    }
}

/// 收起态独立胶囊同样使用设计画布缩放，避免在不同屏幕宽度下字号比例失真。
struct ScaledCapsuleHost: View {
    @ObservedObject var model: IslandViewModel
    @ObservedObject var capsule: CapsuleModel
    @ObservedObject private var appearance = IslandAppearanceSettings.shared
    let topRadius: CGFloat
    let bottomRadius: CGFloat

    var body: some View {
        ScaledCanvas(scale: model.screenScale) { _ in
            CollapsedCapsuleView(
                model: capsule,
                topRadius: topRadius,
                bottomRadius: bottomRadius
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.islandAppearance, appearance.current)
    }
}
