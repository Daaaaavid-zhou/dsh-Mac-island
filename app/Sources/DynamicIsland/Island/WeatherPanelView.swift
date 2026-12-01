import SwiftUI

/// 天气板块的左列：地点 + 未来 5 天折线图 + 每日天气与高低温。
struct WeatherPanelView: View {
    @ObservedObject var weather: WeatherService = WeatherService.shared

    private let accent = Color(red: 0.44, green: 0.68, blue: 0.97)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            switch weather.phase {
            case .ready where !weather.days.isEmpty:
                Spacer(minLength: 2)
                TemperatureLines(days: weather.days, accent: accent)
                    .frame(height: 42)
                Spacer(minLength: 2)
                dayRow
            case .failed(let message):
                failedBody(message)
            default:
                loadingBody
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: "location.fill")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(accent.opacity(0.9))
            Text(weather.placeName.isEmpty ? "读取中" : weather.placeName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            Text("未来 5 天")
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.34))
        }
    }

    private var dayRow: some View {
        HStack(spacing: 0) {
            ForEach(weather.days) { day in
                VStack(spacing: 2) {
                    Text(day.weekday)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(day.id == weather.days.first?.id ? 0.9 : 0.46))
                        .lineLimit(1)
                    Image(systemName: day.symbol)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(height: 14)
                    Text("\(Int(day.high.rounded()))°")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("\(Int(day.low.rounded()))°")
                        .font(.system(size: 10, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.42))
                }
                .frame(maxWidth: .infinity)
                .help(day.condition.isEmpty ? "降水概率 \(day.precip)%" : "\(day.condition)　降水概率 \(day.precip)%")
            }
        }
    }

    private var loadingBody: some View {
        VStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.8)
            Text("正在获取天气…")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failedBody(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: "cloud.slash")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(.white.opacity(0.35))
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
            Text("请检查定位权限，或确认系统「天气」已添加当前位置")
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.26))
            EmptyChip(title: "重试") { weather.retry() }
                .padding(.top, 2)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// 右列：当前实况 + 体感/湿度/风/降水。
struct WeatherDetailView: View {
    @ObservedObject var weather: WeatherService = WeatherService.shared

    private let accent = Color(red: 0.44, green: 0.68, blue: 0.97)

    private var today: WeatherDay? { weather.days.first }

    var body: some View {
        Group {
            if let now = weather.now {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("\(Int(now.temperature.rounded()))")
                                .font(.system(size: 42, weight: .thin, design: .rounded))
                                .foregroundStyle(.white)
                            Text("°C")
                                .font(.system(size: 13.5, weight: .light))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 4) {
                            Image(systemName: now.symbol)
                                .font(.system(size: 20))
                                .foregroundStyle(.white.opacity(0.9))
                            Text(now.condition)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }

                    if let today {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("今天")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.35))
                            Text("\(Int(today.high.rounded()))° / \(Int(today.low.rounded()))°")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.82))
                            Text(today.condition)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.white.opacity(0.35))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 3)
                    }

                    Spacer(minLength: 2)

                    bottomHint

                    HStack(spacing: 0) {
                        metric("体感", "\(Int(now.feelsLike.rounded()))°")
                        metric("湿度", "\(now.humidity)%")
                        metric("风速", "\(now.windLevel) 级")
                        metric("降水", String(format: "%.1f mm", now.precipMM))
                    }
                    .padding(.top, 4)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.white.opacity(0.06))
                            .frame(height: 0.5)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(spacing: 7) {
                    Image(systemName: "location.slash")
                        .font(.system(size: 13, weight: .light))
                        .foregroundStyle(.white.opacity(0.22))
                    Text("系统天气读到后这里显示实况")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.32))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// 有气象预警时显示预警，否则显示今天的穿衣建议。
    @ViewBuilder
    private var bottomHint: some View {
        if let alert = weather.alert {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(alertColor)
                Text(alert.shortText)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                if !alert.issued.isEmpty {
                    Text("\(alert.issued) 发布")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.3))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 3)
            .help(alert.title)
        } else if let today = weather.days.first {
            HStack(spacing: 4) {
                Image(systemName: "tshirt.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.4))
                (Text("今天宜穿 ")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.35))
                 + Text(WeatherAdvisor.clothing(
                    high: today.high,
                    low: today.low,
                    condition: today.condition,
                    precip: today.precip,
                    wind: weather.now?.windSpeed ?? 0
                 ))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7)))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                Spacer(minLength: 0)
            }
            .padding(.bottom, 3)
        }
    }

    private var alertColor: Color {
        switch weather.alert?.level {
        case "红色": return Color(red: 1.0, green: 0.36, blue: 0.36)
        case "橙色": return Color(red: 1.0, green: 0.62, blue: 0.28)
        case "黄色": return Color(red: 1.0, green: 0.85, blue: 0.35)
        default: return Color(red: 0.44, green: 0.68, blue: 0.97)
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.34))
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 高低温折线：上限实线（强调色）、下限虚线（白），每个点带圆点。
struct TemperatureLines: View {
    let days: [WeatherDay]
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let values = days.flatMap { [$0.high, $0.low] }
            let maxValue = (values.max() ?? 1) + 1.5
            let minValue = (values.min() ?? 0) - 1.5
            let span = max(maxValue - minValue, 1)
            let highs = points(days.map(\.high), size: geo.size, min: minValue, span: span)
            let lows = points(days.map(\.low), size: geo.size, min: minValue, span: span)

            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    Path { path in
                        let y = geo.size.height * CGFloat(index) / 2
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geo.size.width, y: y))
                    }
                    .stroke(Color.white.opacity(0.05), lineWidth: 0.5)
                }

                polyline(highs)
                    .stroke(
                        LinearGradient(
                            colors: [accent.opacity(0.95), accent.opacity(0.55)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                    )

                polyline(lows)
                    .stroke(
                        Color.white.opacity(0.32),
                        style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round, dash: [2.5, 2.5])
                    )

                ForEach(Array(highs.enumerated()), id: \.offset) { _, point in
                    Circle()
                        .fill(accent)
                        .frame(width: 3.6, height: 3.6)
                        .position(point)
                }

                ForEach(Array(lows.enumerated()), id: \.offset) { _, point in
                    Circle()
                        .fill(Color.white.opacity(0.5))
                        .frame(width: 2.6, height: 2.6)
                        .position(point)
                }
            }
        }
    }

    private func polyline(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for point in points.dropFirst() {
                path.addLine(to: point)
            }
        }
    }

    private func points(_ values: [Double], size: CGSize, min minValue: Double, span: Double) -> [CGPoint] {
        guard !values.isEmpty else { return [] }
        let count = CGFloat(values.count)
        return values.enumerated().map { index, value in
            let x = (CGFloat(index) + 0.5) / count * size.width
            let ratio = (value - minValue) / span
            let y = size.height - CGFloat(ratio) * size.height
            return CGPoint(x: x, y: min(max(y, 2), size.height - 2))
        }
    }
}
