import Foundation

/// WMO 天气代码 → SF Symbol 与中文描述。
enum WeatherKind {
    static func symbol(for code: Int) -> String {
        switch code {
        case 0: return "sun.max.fill"
        case 1: return "sun.min.fill"
        case 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67: return "cloud.rain.fill"
        case 71, 73, 75, 77: return "cloud.snow.fill"
        case 80, 81: return "cloud.sun.rain.fill"
        case 82: return "cloud.heavyrain.fill"
        case 85, 86: return "cloud.snow.fill"
        case 95: return "cloud.bolt.rain.fill"
        case 96, 99: return "cloud.bolt.fill"
        default: return "cloud.fill"
        }
    }

    static func text(for code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1: return "大致晴"
        case 2: return "多云"
        case 3: return "阴"
        case 45, 48: return "有雾"
        case 51, 53, 55: return "毛毛雨"
        case 56, 57: return "冻毛毛雨"
        case 61: return "小雨"
        case 63: return "中雨"
        case 65: return "大雨"
        case 66, 67: return "冻雨"
        case 71: return "小雪"
        case 73: return "中雪"
        case 75: return "大雪"
        case 77: return "雪粒"
        case 80: return "小阵雨"
        case 81: return "阵雨"
        case 82: return "强阵雨"
        case 85, 86: return "阵雪"
        case 95: return "雷阵雨"
        case 96, 99: return "雷暴伴冰雹"
        default: return "未知"
        }
    }
}

/// 一天的预报。
struct WeatherDay: Identifiable {
    let id: String
    let date: Date
    let code: Int
    let high: Double
    let low: Double
    let precip: Int

    var symbol: String { WeatherKind.symbol(for: code) }
    var condition: String { WeatherKind.text(for: code) }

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

/// 当前实况。
struct WeatherNow {
    let temperature: Double
    let feelsLike: Double
    let humidity: Int
    let wind: Double
    let code: Int

    var symbol: String { WeatherKind.symbol(for: code) }
    var condition: String { WeatherKind.text(for: code) }
}

/// 城市气象预警（来自中央气象台的预警信号）。
struct WeatherAlert: Equatable {
    let title: String
    let kind: String
    let level: String
    let issued: String

    /// 「大风蓝色预警」。
    var shortText: String { "\(kind)\(level)预警" }

    /// 从「湖北省武汉市气象台发布大风蓝色预警信号」里拆出类型与等级。
    static func parse(title: String, issued: String) -> WeatherAlert? {
        guard let published = title.range(of: "发布") else { return nil }
        var tail = String(title[published.upperBound...])
        if let signal = tail.range(of: "预警信号") {
            tail = String(tail[..<signal.lowerBound])
        }
        let levels = ["红色", "橙色", "黄色", "蓝色"]
        guard let level = levels.first(where: { tail.contains($0) }),
              let levelRange = tail.range(of: level) else { return nil }
        let kind = String(tail[..<levelRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        guard !kind.isEmpty else { return nil }
        return WeatherAlert(title: title, kind: kind, level: level, issued: issued)
    }
}

/// 穿衣建议：按今天最低温选基础搭配，再补温差、降水、风与防晒提醒。
enum WeatherAdvisor {
    static func clothing(high: Double, low: Double, code: Int, precip: Int, wind: Double) -> String {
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
        if precip >= 60 || isRainy(code) { parts.append("带伞") }
        if wind >= 25 { parts.append("注意防风") } else if high >= 30 { parts.append("注意防晒") }
        return parts.joined(separator: " · ")
    }

    private static func isRainy(_ code: Int) -> Bool {
        switch code {
        case 51...67, 80...82, 95...99: return true
        default: return false
        }
    }
}
