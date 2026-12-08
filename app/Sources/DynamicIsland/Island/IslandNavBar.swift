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
    @ObservedObject private var power = PowerService.shared
    @AppStorage("island.navigation.showBattery") private var showBattery = true

    /// 左右两条"耳朵"的可视宽度，导航只允许落在这里面。
    private var earWidth: CGFloat {
        max(0, (IslandMetrics.expandedWidth - notchWidth) / 2)
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(navigation.leftItems) { item in
                    button(for: item)
                }
            }
            .frame(width: earWidth, alignment: .leading)

            // 刘海正下方留空，不摆任何控件
            Color.clear.frame(width: notchWidth)

            HStack(spacing: 4) {
                ForEach(navigation.rightFeatures) { item in
                    button(for: item)
                }
                if showBattery {
                    BatteryNavIcon(power: power)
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
        case .vpn:
            VPNNavButton(selected: section == .vpn) {
                section = .vpn
                pickerOpen = false
                VPNService.shared.start()
            }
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
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(iconOpacity))
                .frame(width: 25, height: 24)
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

/// 导航栏里的 VPN 图标，使用和面板 header 一致的 5 格图标。
struct VPNNavButton: View {
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VPNGlyph(size: 13, opacity: selected ? 1 : 0.45)
                .frame(width: 25, height: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(selected ? 0.1 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("VPN 与最近节点")
    }
}

/// 悬停状态放在 ObservableObject 里：Command Line Tools 的 SwiftUI 宏插件不可用，
/// 这里不能用 @State。
@MainActor
final class BatteryHoverModel: ObservableObject {
    @Published private(set) var showTooltip = false
    private var hoverTask: Task<Void, Never>?

    func setHovering(_ inside: Bool) {
        hoverTask?.cancel()
        if inside {
            hoverTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
                self?.showTooltip = true
            }
        } else {
            showTooltip = false
        }
    }

    func cancel() {
        hoverTask?.cancel()
        showTooltip = false
    }
}

/// 设置打开后常驻在导航栏里的环形电量；只读，不抢走点击。
struct BatteryNavIcon: View {
    @ObservedObject var power: PowerService
    @StateObject private var hover = BatteryHoverModel()

    var body: some View {
        RingBattery(
            value: Double(power.percentage),
            size: .compact,
            charging: power.isPluggedIn && !power.isFull,
            lowPowerMode: power.isLowPowerMode,
            animateOnAppear: false,
            showsDigits: false,
            full: power.isFull
        )
        .frame(width: 22, height: 22)
        .frame(width: 25, height: 24)
        .contentShape(Rectangle())
        .onHover { hover.setHovering($0) }
        .onDisappear { hover.cancel() }
        .overlay(alignment: .topTrailing) {
            tooltip
                .offset(y: 26)
                .opacity(hover.showTooltip ? 1 : 0)
                .scaleEffect(hover.showTooltip ? 1 : 0.96, anchor: .topTrailing)
                .animation(.easeOut(duration: 0.12), value: hover.showTooltip)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .zIndex(30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("剩余电量")
        .accessibilityValue("\(power.percentage)%")
    }

    /// 和 macOS 帮助标签同样的克制样式：小字号、圆角、细描边和轻阴影。
    private var tooltip: some View {
        Text("剩余电量 \(power.percentage)%")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.92))
            .monospacedDigit()
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(white: 0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.32), radius: 6, y: 2)
            )
            .fixedSize()
    }
}
