import Foundation

/// 系统「天气」App 的天气描述（中文）→ SF Symbol。
enum WeatherKind {
    static func symbol(for condition: String) -> String {
        if condition.contains("雷") { return "cloud.bolt.rain.fill" }
        if condition.contains("雪") || condition.contains("冰雹") { return "cloud.snow.fill" }
        if condition.contains("暴雨") || condition.contains("大雨") || condition.contains("强雨") { return "cloud.heavyrain.fill" }
        if condition.contains("阵雨") || condition.contains("阵雪") { return "cloud.sun.rain.fill" }
        if condition.contains("雨") || condition.contains("毛毛") { return "cloud.rain.fill" }
        if condition.contains("雾") || condition.contains("霾") || condition.contains("沙尘") { return "cloud.fog.fill" }
        if condition.contains("阴") { return "cloud.fill" }
        // 「大部晴朗无云」也含「云」，所以先判断晴，再判断云
        if condition.contains("晴") { return "sun.max.fill" }
        if condition.contains("云") { return "cloud.sun.fill" }
        return "cloud.fill"
    }
}

/// 一天的预报（来自系统天气 App 的「10 天预报」列表）。
struct WeatherDay: Identifiable {
    let id: String
    let date: Date
    let condition: String
    let high: Double
    let low: Double
    /// 降雨概率（%），系统天气没有给出时为 0。
    let precip: Int

    var symbol: String { WeatherKind.symbol(for: condition) }

    /// 今天 / 明天 / 周三。
    var weekday: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInTomorrow(date) { return "明天" }
        return Self.weekdayFormatter.string(from: date)
    }

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEE"
        return formatter
    }()
}

/// 当前实况（来自系统天气 App 的顶部摘要与详情卡片）。
struct WeatherNow {
    let temperature: Double
    let feelsLike: Double
    let humidity: Int
    /// 蒲福风级，例如 2 表示「风力 2 级」。
    let windLevel: Int
    /// 今日降水量（毫米），系统天气没给时为 0。
    let precipMM: Double
    let condition: String

    var symbol: String { WeatherKind.symbol(for: condition) }

    /// 把风级换算成 km/h，给穿衣建议判断「注意防风」用。
    var windSpeed: Double {
        let table: [Double] = [0.5, 2, 8, 15, 23, 32, 43, 54, 66, 79, 92, 105, 118]
        return table[min(max(windLevel, 0), table.count - 1)]
    }
}

/// 气象预警（来自系统天气 App 顶部的预警横幅）。
struct WeatherAlert: Equatable {
    let title: String
    let kind: String
    let level: String
    let issued: String

    /// 「大风蓝色预警」。
    var shortText: String { "\(kind)\(level)预警" }

    /// 从「大风蓝色预警」这类横幅文本里拆出类型、等级与发布时间。
    static func parse(text: String, issued: String = "") -> WeatherAlert? {
        let cleaned = text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.contains("预警") else { return nil }
        let levels = ["红色", "橙色", "黄色", "蓝色"]
        guard let level = levels.first(where: { cleaned.contains($0) }),
              let levelRange = cleaned.range(of: level) else { return nil }

        var head = String(cleaned[..<levelRange.lowerBound])
        // 「湖北省武汉市气象台发布大风」→ 取「发布」之后的类型
        if let published = head.range(of: "发布", options: .backwards) {
            head = String(head[published.upperBound...])
        }
        head = head.replacingOccurrences(of: "气象台", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !head.isEmpty, head.count <= 12 else { return nil }
        return WeatherAlert(title: cleaned, kind: head, level: level, issued: issued)
    }
}

/// 今天的穿衣建议（用系统天气的高低温、天气描述、降雨概率与风力推导）。
enum WeatherAdvisor {
    static func clothing(high: Double, low: Double, condition: String, precip: Int, wind: Double) -> String {
        var parts: [String] = []

        switch low {
        case ..<0: parts.append("羽绒服 + 厚裤")
        case ..<6: parts.append("厚外套")
        case ..<12: parts.append("大衣或薄羽绒")
        case ..<17: parts.append("外套 + 长袖")
        case ..<22: parts.append("薄外套")
        case ..<26: parts.append("长袖或短袖")
        default: parts.append("短袖短裤")
        }

        if high - low >= 10 { parts.append("早晚温差大") }

        let wet = condition.contains("雨") || condition.contains("雪") || condition.contains("雷")
        if precip >= 60 || wet { parts.append("带伞") }

        if wind >= 25 {
            parts.append("注意防风")
        } else if high >= 30 && precip < 40 {
            parts.append("注意防晒")
        }

        return parts.joined(separator: " · ")
    }
}
