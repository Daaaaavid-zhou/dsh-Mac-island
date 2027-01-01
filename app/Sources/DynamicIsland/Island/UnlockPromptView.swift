import SwiftUI

/// 锁定收起态下，用双击或双指点击唤出的独立解锁胶囊。
/// 它浮在岛下方，不改变收起态的形状，也不展开岛体。
struct UnlockPromptView: View {
    @ObservedObject var model: IslandViewModel
    @ObservedObject private var appearance = IslandAppearanceSettings.shared
    var onUnlock: () -> Void

    /// 和岛下歌词胶囊同高、同圆角曲线。
    static let designSize = CGSize(width: 208, height: IslandMetrics.capsuleHeight)
    private var promptShape: CapsuleCornerShape {
        CapsuleCornerShape(
            topRadius: IslandMetrics.capsuleHeight / 2,
            bottomRadius: IslandMetrics.capsuleHeight / 2
        )
    }

    var body: some View {
        ScaledCanvas(scale: model.screenScale) { _ in
            prompt
                .frame(width: Self.designSize.width, height: Self.designSize.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.islandAppearance, appearance.current)
    }

    private var prompt: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.52))
            Text("已锁定")
                .islandFont(size: 11.5, weight: .medium)
                .foregroundStyle(.white.opacity(0.66))
            Spacer(minLength: 4)
            Button(action: onUnlock) {
                HStack(spacing: 4) {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("解除锁定")
                        .islandFont(size: 11.5, weight: .semibold)
                }
                .foregroundStyle(.white.opacity(0.95))
                .padding(.horizontal, 10)
                .frame(height: 27)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.13))
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("解除锁定")
        }
        .padding(.leading, 13)
        .padding(.trailing, 3)
        .frame(width: Self.designSize.width, height: Self.designSize.height)
        .background {
            // 岛下解锁提示与歌词胶囊一样保持黑色，不随玻璃主题染色。
            promptShape
                .fill(Color.black)
                .overlay(
                    promptShape
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.8)
                )
        }
    }
}
