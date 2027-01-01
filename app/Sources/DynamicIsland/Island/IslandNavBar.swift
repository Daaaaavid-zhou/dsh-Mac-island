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
    /// 当前是否锁定；锁定键固定在右耳，不参与自定义排序。
    var locked: Bool = false
    var onToggleLock: () -> Void = {}

    @ObservedObject private var navigation = NavigationSettings.shared
    @ObservedObject private var power = PowerService.shared
    @AppStorage("island.navigation.showBattery") private var showBattery = true
    @AppStorage("island.navigation.showLock") private var showLock = true

    /// 左右两条"耳朵"的可视宽度，导航只允许落在这里面。
    private var earWidth: CGFloat {
        max(0, (IslandMetrics.expandedWidth - notchWidth) / 2)
    }

    /// 右耳固定包含设置；电量环与置顶锁可在功能页隐藏，自定义功能项最多两个。
    /// 控件多时只等比收紧右耳的按钮宽度，绝不越过刘海或右边缘。
    private var rightControlCount: Int {
        navigation.rightFeatures.count
            + (showBattery ? 1 : 0)
            + (showLock ? 1 : 0)
            + 1
    }

    private var rightSpacing: CGFloat {
        rightControlCount >= 6 ? 2 : 4
    }

    private var rightButtonWidth: CGFloat {
        let count = CGFloat(max(1, rightControlCount))
        let gaps = CGFloat(max(0, rightControlCount - 1)) * rightSpacing
        return min(25, max(16, (earWidth - gaps) / count))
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

            HStack(spacing: rightSpacing) {
                // 右耳从右往左编号：靠近屏幕右边缘的是第 1 项，越靠刘海序号越大。
                ForEach(Array(navigation.rightFeatures.reversed())) { item in
                    button(for: item, width: rightButtonWidth)
                }
                if showBattery {
                    BatteryNavIcon(power: power, width: rightButtonWidth)
                }
                if showLock {
                    NavIconButton(
                        // 与相机、设置等实心图标同一视觉密度；未锁定用开锁，锁定时用闭锁。
                        icon: locked ? "lock.fill" : "lock.open.fill",
                        help: locked ? "已锁定 · 点击收起的锁解除" : "锁定灵动岛",
                        selected: locked,
                        width: rightButtonWidth,
                        weight: .bold,
                        iconSize: 13
                    ) {
                        DebugLog.line("lock click locked=\(locked)")
                        onToggleLock()
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.82)))
                }
                button(for: .settings, width: rightButtonWidth)
            }
            .frame(width: earWidth, alignment: .trailing)
            .animation(FeatureMotion.reorder, value: navigation.rightFeatures)
            .animation(.easeOut(duration: 0.16), value: showLock)
            .animation(.easeOut(duration: 0.16), value: showBattery)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func button(for item: IslandNavItem, width: CGFloat = 25) -> some View {
        switch item {
        case .vpn:
            VPNNavButton(selected: section == .vpn) {
                section = .vpn
                pickerOpen = false
                VPNService.shared.start()
            }
            .frame(width: width)
        case .airdrop:
            NavIconButton(icon: item.icon, help: item.help, width: width) {
                onAirdrop()
            }
        case .settings:
            NavIconButton(
                icon: item.icon,
                help: item.help,
                selected: section == .settings,
                width: width
            ) {
                DebugLog.line("settings click")
                onSettings()
            }
        default:
            if let target = item.section {
                NavIconButton(
                    icon: item.icon,
                    help: item.help,
                    selected: section == target,
                    width: width
                ) {
                    DebugLog.line("tab click -> \(target.rawValue)")
                    section = target
                    pickerOpen = false
                    if target == .weather { WeatherService.shared.start() }
                    if target == .calendar { CalendarService.shared.start() }
                    if target == .tasks { HarnessService.shared.start() }
                    if target == .notes { NotesService.shared.refreshIfNeeded() }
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
    var width: CGFloat = 25
    var weight: Font.Weight = .medium
    var iconSize: CGFloat = 12.5
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: weight))
                .foregroundStyle(.white.opacity(iconOpacity))
                .frame(width: width, height: 24)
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
    var width: CGFloat = 25
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VPNGlyph(size: 13, opacity: selected ? 1 : 0.45)
                .frame(width: width, height: 24)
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
    var width: CGFloat = 25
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
        .frame(width: width, height: 24)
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
            .islandFont(size: 11, weight: .medium)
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
