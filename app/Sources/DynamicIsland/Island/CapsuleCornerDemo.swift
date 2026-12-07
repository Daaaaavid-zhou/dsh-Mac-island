import AppKit
import SwiftUI

/// 调试：把「30 高 / 上下 15」和「52 高 / 上下 26」两种胶囊并排放在岛下方，
/// 用同一个 CapsuleModel 的内容直接对比圆角与高度。
struct CapsuleCornerDemoView: View {
    var body: some View {
        VStack(spacing: 9) {
            HStack(alignment: .top, spacing: 12) {
                option(title: "A · 30 高 · 上下 15", height: 30, radius: 15)
                option(title: "B · 52 高 · 上下 26", height: 52, radius: 26)
            }
            Text("同一句歌词，只差高度和圆角")
                .font(.system(size: 9.5, weight: .regular))
                .foregroundStyle(.white.opacity(0.35))
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: CapsuleCornerDemo.size.width, height: CapsuleCornerDemo.size.height, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.8)
        )
    }

    private func option(title: String, height: CGFloat, radius: CGFloat) -> some View {
        VStack(spacing: 6) {
            CollapsedCapsuleView(
                model: CapsuleModel.shared,
                topRadius: radius,
                bottomRadius: radius
            )
            .frame(width: 146, height: height)
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
    }
}

/// 只在 ISLAND_CAPSULE_CORNER_DEMO=1 时显示的一次性对比浮层。
@MainActor
enum CapsuleCornerDemo {
    static let size = CGSize(width: 340, height: 120)
    private static var panel: CapsulePanel?

    static func showIfRequested(islandFrame: NSRect? = nil) {
        guard ProcessInfo.processInfo.environment["ISLAND_CAPSULE_CORNER_DEMO"] == "1" else { return }
        show(islandFrame: islandFrame)
    }

    static func show(islandFrame: NSRect? = nil) {
        guard panel == nil else { return }
        // 优先用真实岛面板的 frame，保证卡片与岛底保持 capsuleGap，不压住任务条。
        let screen = ScreenGeometry.targetScreen()
        let island = islandFrame ?? ScreenGeometry.collapsedFrame(
            screen: screen,
            extraWidth: IslandMetrics.collapsedExtraWidth + IslandMetrics.surfaceBleed * 2,
            topOverhang: IslandMetrics.surfaceOverhang
        )
        let frame = CGRect(
            x: island.midX - size.width / 2,
            y: island.minY - IslandMetrics.capsuleGap - size.height,
            width: size.width,
            height: size.height
        ).integral
        let demo = CapsulePanel(contentRect: frame)
        // 浮在真实胶囊之上：真实胶囊会从同一位置淡入，对比卡片直接盖住它。
        demo.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        demo.ignoresMouseEvents = true
        let host = NSHostingView(rootView: CapsuleCornerDemoView())
        host.frame = NSRect(origin: .zero, size: size)
        demo.contentView = host
        demo.orderFrontRegardless()
        panel = demo
    }
}
