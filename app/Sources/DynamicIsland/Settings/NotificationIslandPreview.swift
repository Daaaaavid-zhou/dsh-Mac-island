import SwiftUI

/// 通知页预览：复用真实通知视图与已保存外观，字体、字号、玻璃色彩、随媒体取色和背景流动一起变。
struct NotificationIslandPreview: View {
    @ObservedObject var model: IslandViewModel
    @ObservedObject private var appearance = IslandAppearanceSettings.shared
    @ObservedObject private var media = MediaController.shared
    @ObservedObject private var power = PowerService.shared

    private let previewWidth: CGFloat = 451

    var body: some View {
        let snapshot = appearance.current
        let fullHeight = model.designTopInset + model.notificationStackHeight
        let width = IslandMetrics.expandedWindowWidth
        let shape = IslandSurfaceShape(
            bottomRadius: IslandMetrics.expandedCorner,
            surfaceBleed: IslandMetrics.surfaceBleed
        )
        let scale = previewWidth / width
        // 与真实通知一致：随媒体且当前有真实封面配方时使用它；否则由背景层回落到所选色卡。
        let recipe: GlassTintRecipe? = snapshot.followsMediaArtwork ? media.glassRecipe : nil
        ZStack(alignment: .top) {
            if snapshot.usesLiquidGlass {
                LiquidGlassBackdrop(
                    tint: snapshot.glassTint,
                    recipe: recipe,
                    topInset: model.designTopInset,
                    animated: snapshot.backgroundMotion && !power.isLowPowerMode
                )
                .frame(width: width, height: fullHeight)
                .clipShape(shape)
                .overlay {
                    LiquidGlassRim(
                        shape: shape,
                        tint: snapshot.glassTint,
                        recipe: recipe,
                        topInset: model.designTopInset
                    )
                    .frame(width: width, height: fullHeight)
                }
            } else {
                shape
                    .fill(Color.black)
                    .frame(width: width, height: fullHeight)
            }

            IslandNotificationOverlay(model: model)
                .environment(\.islandAppearance, snapshot)
                .frame(width: width, height: fullHeight, alignment: .top)
        }
        .frame(width: width, height: fullHeight, alignment: .top)
        .clipShape(shape)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: previewWidth, height: fullHeight * scale, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
