import SwiftUI

/// 展开态顶部导航：可配置的功能项，设置键固定在最右。
/// 整条放在刘海高度带里，正好落在两侧"耳朵"上，不额外占用内容高度。
struct IslandNavBar: View {
    @Binding var section: IslandSection
    /// 播放源选择器开合状态（切走分区时收起）。
    @Binding var pickerOpen: Bool
    /// 刘海宽度：中间这块是屏幕物理开孔，任何内容画在那里都会被硬件挡住。
    var notchWidth: CGFloat = 208
    var onAirdrop: () -> Void
    var onSettings: () -> Void

    @ObservedObject private var navigation = NavigationSettings.shared

    /// 左右两条"耳朵"的可视宽度，导航只允许落在这里面。
    private var earWidth: CGFloat {
        max(0, (IslandMetrics.expandedWidth - notchWidth) / 2)
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                ForEach(navigation.leftItems) { item in
                    button(for: item)
                }
            }
            .frame(width: earWidth, alignment: .leading)

            // 刘海正下方留空，不摆任何控件
            Color.clear.frame(width: notchWidth)

            HStack(spacing: 5) {
                ForEach(navigation.rightFeatures) { item in
                    button(for: item)
                }
                NavIconButton(
                    icon: "lock.shield.fill",
                    help: "VPN 与最近节点",
                    selected: section == .vpn
                ) {
                    section = .vpn
                    pickerOpen = false
                    VPNService.shared.start()
                }
                button(for: .settings)
            }
            .frame(width: earWidth, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func button(for item: IslandNavItem) -> some View {
        switch item {
        case .airdrop:
            NavIconButton(icon: item.icon, help: item.help) {
                onAirdrop()
            }
        case .settings:
            NavIconButton(
                icon: item.icon,
                help: item.help,
                selected: section == .settings
            ) {
                DebugLog.line("settings click")
                onSettings()
            }
        default:
            if let target = item.section {
                NavIconButton(
                    icon: item.icon,
                    help: item.help,
                    selected: section == target
                ) {
                    DebugLog.line("tab click -> \(target.rawValue)")
                    section = target
                    pickerOpen = false
                    if target == .weather { WeatherService.shared.start() }
                    if target == .calendar { CalendarService.shared.start() }
                    if target == .tasks { HarnessService.shared.start() }
                }
            }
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
                .frame(width: 28, height: 24)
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
