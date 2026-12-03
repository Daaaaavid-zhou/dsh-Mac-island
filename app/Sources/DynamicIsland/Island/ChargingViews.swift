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

/// 收起态的两只耳朵：左耳实心电池，右耳粗环 + 百分比 + 中心闪电。
struct ChargingEarsView: View {
    @ObservedObject var power: PowerService = PowerService.shared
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
            solidBattery
                .position(leftCenter)
            ringBattery
                .position(rightCenter)
        }
        .frame(width: hostWidth, height: topInset, alignment: .topLeading)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.5), value: power.percentage)
        .animation(.easeOut(duration: 0.22), value: power.isCharging)
    }

    /// 实心电池：没有描边，只有深色电池仓 + 彩色电量 + 一层很淡的高光。
    private var solidBattery: some View {
        ZStack(alignment: .leading) {
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.11))
                .frame(width: 27, height: 13)

            RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.62), color],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: max(3.5, 23 * level), height: 9)
                .padding(.leading, 2)

            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(Color.white.opacity(0.16))
                .frame(width: max(2.5, 19 * level), height: 2)
                .padding(.leading, 4)
                .offset(y: -3)

            Image(systemName: power.isFull ? "checkmark" : "bolt.fill")
                .font(.system(size: 6.8, weight: .black))
                .foregroundStyle(.white.opacity(0.96))
                .shadow(color: .black.opacity(0.25), radius: 1)
                .padding(.leading, 4)

            Capsule(style: .continuous)
                .fill(color.opacity(0.55))
                .frame(width: 2, height: 5)
                .offset(x: 28)
        }
        .frame(width: 31, height: 13)
        .shadow(color: color.opacity(power.isCharging ? 0.28 : 0), radius: 3)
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

            Text("\(power.percentage)%")
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.9))
                .monospacedDigit()
        }
        .frame(height: 22)
    }
}

/// 展开态媒体页的充电面板：灰色底圈 + 粗绿色渐变弧，充满后保留环形电量并显示「已充满」。
struct ChargingPanelView: View {
    @ObservedObject var power: PowerService = PowerService.shared

    private var level: Double { Double(power.percentage) / 100.0 }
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
                            colors: [
                                chargingGreen.opacity(0.55),
                                chargingGreen,
                                chargingMint,
                                chargingGreen
                            ],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: chargingGreen.opacity(0.5), radius: 6)
                    .animation(.easeInOut(duration: 0.8), value: level)

                VStack(spacing: 0) {
                    Image(systemName: power.isFull ? "checkmark" : "bolt.fill")
                        .font(.system(size: 11, weight: .black))
                        .foregroundStyle(.white)
                    Text("\(power.percentage)%")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.96))
                        .monospacedDigit()
                }
                .shadow(color: .black.opacity(0.18), radius: 2)
            }
            .frame(width: 62, height: 62)

            VStack(alignment: .leading, spacing: 4) {
                Text(status)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                Text(power.isFull ? "已连接电源，电池已充满" : "连接电源，电量正在回升")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.34))
                Text("电池 \(power.percentage)%")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.58))
            }
            Spacer(minLength: 0)
        }
        .frame(width: 200, height: 78, alignment: .leading)
        .animation(.easeInOut(duration: 0.3), value: power.isFull)
    }
}
