import SwiftUI

private let chargingGreen = Color(red: 0.30, green: 0.85, blue: 0.52)
private let chargingYellow = Color(red: 0.98, green: 0.74, blue: 0.22)
private let chargingRed = Color(red: 0.97, green: 0.32, blue: 0.34)

private func chargingColor(_ color: ChargingColor) -> Color {
    switch color {
    case .red: return chargingRed
    case .yellow: return chargingYellow
    case .green: return chargingGreen
    }
}

/// 收起态的两只耳朵：左耳只留充电电池图标，右耳粗环 + 可选百分比 + 中心闪电。
struct ChargingEarsView: View {
    @ObservedObject var power: PowerService = PowerService.shared
    @AppStorage("island.charging.showPercentage") private var showPercentage = true
    var topInset: CGFloat
    var notchWidth: CGFloat
    var hostWidth: CGFloat

    private var collapsedWidth: CGFloat {
        IslandMetrics.collapsedExtraWidth + notchWidth
    }

    private var wing: CGFloat { IslandMetrics.collapsedExtraWidth / 2 }

    private var leftCenter: CGPoint {
        CGPoint(
            x: (hostWidth - collapsedWidth) / 2 + wing / 2 - 4,
            y: topInset / 2 - 2.5
        )
    }

    private var rightCenter: CGPoint {
        CGPoint(
            x: (hostWidth + collapsedWidth) / 2 - wing / 2,
            y: topInset / 2
        )
    }

    private var color: Color { chargingColor(power.levelColor) }
    private var level: Double { Double(power.percentage) / 100.0 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            batteryIcon
                .position(leftCenter)
            ringBattery
        }
        .frame(width: hostWidth, height: topInset, alignment: .topLeading)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.5), value: power.percentage)
        .animation(.easeOut(duration: 0.22), value: power.isCharging)
    }

    /// 收起态左耳：一整块电量，不再分成五格。
    private var batteryIcon: some View {
        let width: CGFloat = 20.4
        let height: CGFloat = 10.2
        let inset: CGFloat = 1.4
        let fillWidth = max(0, (width - inset * 2) * level)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2.8, style: .continuous)
                .fill(Color.black.opacity(0.92))
            RoundedRectangle(cornerRadius: 1.6, style: .continuous)
                .fill(color)
                .frame(width: fillWidth, height: height - inset * 2)
                .padding(.leading, inset)
        }
        .frame(width: width, height: height)
        .shadow(color: color.opacity(0.22), radius: 2.4)
    }

    /// 环形电量：复用 RingBattery，保持和展开态一致的弧线与配色。
    private var ringBattery: some View {
        HStack(spacing: 4) {
            RingBattery(
                value: Double(power.percentage),
                size: .compact,
                charging: !power.isFull,
                lowPowerMode: power.isLowPowerMode,
                animateOnAppear: false,
                full: power.isFull
            )
            .frame(width: 22, height: 22)

            if showPercentage {
                Text("\(power.percentage)%")
                    .islandFont(size: 9.5, weight: .semibold, design: .rounded)
                    .foregroundStyle(.white.opacity(0.9))
                    .monospacedDigit()
                    .lineLimit(1)
                    // 右耳可用宽度固定；增大字号后让百分比在剩余空间里收缩，
                    // 不再被岛的圆角轮廓裁掉最后一位。
                    .minimumScaleFactor(0.5)
            }
        }
        .frame(width: wing + 2, height: 22, alignment: .trailing)
        .position(x: rightCenter.x - 4, y: rightCenter.y)
    }
}

/// 展开态任意板块接入电源时覆盖 3 秒的大号充电画面。
struct ChargingFlashView: View {
    @ObservedObject var power: PowerService = PowerService.shared
    @AppStorage("island.charging.showPercentage") private var showPercentage = true
    @Environment(\.islandAppearance) private var appearance

    private var status: String {
        if power.isFull { return "已充满" }
        return power.isCharging ? "正在充电" : "已接通电源"
    }

    var body: some View {
        HStack(spacing: 20) {
            ZStack {
                if appearance.usesLiquidGlass {
                    ChargingBreathGlow(
                        color: chargingColor(power.levelColor),
                        active: !LiquidGlassAccessibility.loopsSuppressed
                    )
                }
                RingBattery(
                    value: Double(power.percentage),
                    size: .expanded,
                    charging: !power.isFull,
                    lowPowerMode: power.isLowPowerMode,
                    animateOnAppear: false,
                    showsDigits: showPercentage,
                    full: power.isFull
                )
                .scaleEffect(92.0 / 52.0)
            }
            .frame(width: 92, height: 92)

            VStack(alignment: .leading, spacing: 7) {
                Text(status)
                    .islandFont(size: 20, weight: .semibold)
                    .foregroundStyle(.white.opacity(0.96))

            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 底色由岛体负责：黑色主题画纯黑，液态玻璃主题画同色系薄雾。
        .background(Color.clear)
        .animation(.easeInOut(duration: 0.3), value: power.isFull)
    }
}

/// 液态玻璃充电时的静态柔光。持续运动只留给背景流动，
/// 电量弧只做一次短扫弧；光晕不再独立占用 30fps 重绘。
private struct ChargingBreathGlow: View {
    let color: Color
    var active: Bool = true

    var body: some View {
        if active { halo(wave: 0.42).allowsHitTesting(false) }
    }

    private func halo(wave: Double) -> some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: color.opacity(0.42), location: 0),
                            .init(color: color.opacity(0.30), location: 0.34),
                            .init(color: color.opacity(0.12), location: 0.68),
                            .init(color: color.opacity(0), location: 1),
                        ],
                        center: .center,
                        startRadius: 8,
                        endRadius: 82
                    )
                )
                .frame(width: 164, height: 164)
                .scaleEffect(0.84 + 0.18 * wave)
                .opacity(0.58 + 0.34 * wave)
                .blur(radius: 3)

            Circle()
                .strokeBorder(color.opacity(0.16 + 0.16 * wave), lineWidth: 1.1)
                .frame(width: 106 + 11 * wave, height: 106 + 11 * wave)
                .blur(radius: 0.8)
        }
        .allowsHitTesting(false)
    }
}
