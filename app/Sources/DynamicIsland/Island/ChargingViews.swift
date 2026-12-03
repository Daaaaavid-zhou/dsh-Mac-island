import SwiftUI

private let chargingGreen = Color(red: 0.30, green: 0.85, blue: 0.52)
private let chargingMint = Color(red: 0.62, green: 0.96, blue: 0.72)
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

    private var batterySymbol: String {
        switch power.percentage {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            batteryIcon
                .position(leftCenter)
            ringBattery
                .position(rightCenter)
        }
        .frame(width: hostWidth, height: topInset, alignment: .topLeading)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.5), value: power.percentage)
        .animation(.easeOut(duration: 0.22), value: power.isCharging)
    }

    /// 无描边的实心电池：深色电池仓 + 彩色电量条 + 小凸点，整体比 SF Symbol 小一圈。
    private var batteryIcon: some View {
        HStack(spacing: 1.2) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2.8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.55), color.opacity(0.30)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.86), color],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: max(2.2, 19.2 * level), height: 9)
                    .padding(.leading, 0.6)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 6.8, weight: .black))
                    .foregroundStyle(.white.opacity(0.96))
                    .shadow(color: .black.opacity(0.5), radius: 0.6)
                    .offset(x: 0.4)
            }
            .frame(width: 20.4, height: 10.2)

            Capsule()
                .fill(color.opacity(0.75))
                .frame(width: 1.6, height: 4.2)
        }
        .shadow(color: color.opacity(0.22), radius: 2.4)
    }

    /// 环形电量：粗弧 + 实心圆心，视觉上更接近 Apple 的充电环。
    private var ringBattery: some View {
        HStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.055))
                Circle()
                    .stroke(Color.white.opacity(0.13), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(0.03, level))
                    .stroke(
                        AngularGradient(
                            colors: [color.opacity(0.55), color, chargingMint, color],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: color.opacity(0.35), radius: 2.5)
                Image(systemName: power.isFull ? "checkmark" : "bolt.fill")
                    .font(.system(size: 8, weight: .black))
                    .foregroundStyle(.white.opacity(0.95))
                    .shadow(color: color.opacity(0.4), radius: 2)
            }
            .frame(width: 21, height: 21)

            if showPercentage {
                Text("\(power.percentage)%")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .monospacedDigit()
            }
        }
        .frame(height: 22)
    }
}

/// 展开态任意板块接入电源时覆盖 3 秒的大号充电画面。
struct ChargingFlashView: View {
    @ObservedObject var power: PowerService = PowerService.shared
    @AppStorage("island.charging.showPercentage") private var showPercentage = true

    private var level: Double { Double(power.percentage) / 100.0 }
    private var tint: Color { chargingColor(power.levelColor) }

    private var status: String {
        if power.isFull { return "已充满" }
        return power.isCharging ? "正在充电" : "已接通电源"
    }

    var body: some View {
        HStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.045))
                Circle()
                    .stroke(Color.white.opacity(0.10), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: max(0.02, level))
                    .stroke(
                        AngularGradient(
                            colors: [tint.opacity(0.55), tint, chargingMint, tint],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 8, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: tint.opacity(0.45), radius: 7)
                    .animation(.easeInOut(duration: 0.8), value: level)

                VStack(spacing: 1) {
                    Image(systemName: power.isFull ? "checkmark" : "bolt.fill")
                        .font(.system(size: 15, weight: .black))
                        .foregroundStyle(.white)
                    if showPercentage {
                        Text("\(power.percentage)%")
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.96))
                            .monospacedDigit()
                    }
                }
            }
            .frame(width: 92, height: 92)

            VStack(alignment: .leading, spacing: 7) {
                Text(status)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.96))

            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .animation(.easeInOut(duration: 0.3), value: power.isFull)
    }
}

/// 展开态媒体页的充电面板：灰色底圈 + 粗绿弧，充满后保留环形电量。
struct ChargingPanelView: View {
    @ObservedObject var power: PowerService = PowerService.shared
    @AppStorage("island.charging.showPercentage") private var showPercentage = true

    private var level: Double { Double(power.percentage) / 100.0 }
    private var tint: Color { chargingColor(power.levelColor) }
    private var status: String {
        if power.isFull { return "已充满" }
        return power.isCharging ? "正在充电" : "已接通电源"
    }

    var body: some View {
        HStack(spacing: 15) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.045))
                Circle()
                    .stroke(Color.white.opacity(0.10), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: max(0.02, level))
                    .stroke(
                        AngularGradient(
                            colors: [tint.opacity(0.55), tint, chargingMint, tint],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: tint.opacity(0.5), radius: 6)
                    .animation(.easeInOut(duration: 0.8), value: level)

                VStack(spacing: 0) {
                    Image(systemName: power.isFull ? "checkmark" : "bolt.fill")
                        .font(.system(size: 11, weight: .black))
                        .foregroundStyle(.white)
                    if showPercentage {
                        Text("\(power.percentage)%")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.96))
                            .monospacedDigit()
                    }
                }
                .shadow(color: .black.opacity(0.18), radius: 2)
            }
            .frame(width: 62, height: 62)

            VStack(alignment: .leading, spacing: 4) {
                Text(status)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))

            }
            Spacer(minLength: 0)
        }
        .frame(width: 200, height: 78, alignment: .leading)
        .animation(.easeInOut(duration: 0.3), value: power.isFull)
    }
}
