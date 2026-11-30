import SwiftUI

/// 展开态顶部导航：左二（媒体、日历）右二（隔空投送、AI）。
/// 整条放在刘海高度带里，正好落在两侧"耳朵"上，不额外占用内容高度。
struct IslandNavBar: View {
    @Binding var section: IslandSection
    var onAirdrop: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            tab(.media, icon: "play.rectangle.fill", help: "媒体播放")
            tab(.calendar, icon: "calendar", help: "日历日程")
            tab(.weather, icon: "sun.max.fill", help: "天气")

            Spacer(minLength: 0)

            NavIconButton(icon: "dot.radiowaves.left.and.right", help: "隔空投送") {
                onAirdrop()
            }
            NavIconButton(icon: "sparkles", help: "AI 查看（即将上线）", enabled: false) {}
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tab(_ value: IslandSection, icon: String, help: String) -> some View {
        NavIconButton(icon: icon, help: help, selected: section == value) {
            DebugLog.line("tab click -> \(value.rawValue)")
            section = value
            if value == .weather { WeatherService.shared.start() }
        }
    }
}

/// 导航图标按钮：选中时白图标 + 浅底胶囊，未选中弱化成半透明。
struct NavIconButton: View {
    let icon: String
    let help: String
    var selected = false
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(iconOpacity))
                .frame(width: 32, height: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(selected ? 0.1 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    private var iconOpacity: Double {
        if !enabled { return 0.3 }
        return selected ? 1.0 : 0.45
    }
}
