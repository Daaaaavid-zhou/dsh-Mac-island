import Foundation

/// 月历里一天的节日 / 节气信息。
struct CalendarDayMark: Equatable {
    let holiday: String?
    let solarTerm: String?

    var isEmpty: Bool { holiday == nil && solarTerm == nil }

    /// 完整的展示文字；清明这种节日和节气同名的只显示一次。
    var label: String? {
        switch (holiday, solarTerm) {
        case let (holiday?, solarTerm?) where holiday != solarTerm:
            return "\(holiday) · \(solarTerm)"
        case let (holiday?, _):
            return holiday
        case let (_, solarTerm?):
            return solarTerm
        default:
            return nil
        }
    }
}

/// 离线计算中国节日和二十四节气，不依赖网络或系统日历内容。
enum ChineseCalendarMarks {
    private static let solarTermNames = [
        "小寒", "大寒", "立春", "雨水", "惊蛰", "春分",
        "清明", "谷雨", "立夏", "小满", "芒种", "夏至",
        "小暑", "大暑", "立秋", "处暑", "白露", "秋分",
        "寒露", "霜降", "立冬", "小雪", "大雪", "冬至"
    ]

    /// 每个节气对应的太阳黄经，单位度。
    private static let solarTermLongitudes: [Double] = [
        285, 300, 315, 330, 345, 0, 15, 30, 45, 60, 75, 90,
        105, 120, 135, 150, 165, 180, 195, 210, 225, 240, 255, 270
    ]

    private static var termCache: [Int: [Date]] = [:]

    static func mark(for date: Date, calendar: Calendar = .current) -> CalendarDayMark {
        var holiday = holiday(for: date, calendar: calendar)
        let solar = solarTerm(for: date, calendar: calendar)
        // 清明既是节气也是法定节日，用节日色标记一次。
        if solar == "清明" { holiday = holiday ?? "清明" }
        return CalendarDayMark(holiday: holiday, solarTerm: solar)
    }

    // MARK: - 节日

    static func holiday(for date: Date, calendar: Calendar = .current) -> String? {
        let day = calendar.dateComponents([.month, .day], from: date)
        switch (day.month, day.day) {
        case (1, 1): return "元旦"
        case (5, 1): return "劳动节"
        case (10, 1): return "国庆节"
        default: break
        }

        var lunar = Calendar(identifier: .chinese)
        lunar.timeZone = calendar.timeZone
        let lc = lunar.dateComponents([.month, .day, .isLeapMonth], from: date)
        guard lc.isLeapMonth != true else { return nil }
        switch (lc.month, lc.day) {
        case (1, 1): return "春节"
        case (1, 15): return "元宵节"
        case (5, 5): return "端午节"
        case (8, 15): return "中秋节"
        case (9, 9): return "重阳节"
        case (12, 8): return "腊八节"
        default: break
        }

        // 除夕：第二天是正月初一。
        if let next = calendar.date(byAdding: .day, value: 1, to: date) {
            let nd = lunar.dateComponents([.month, .day], from: next)
            if nd.month == 1, nd.day == 1 { return "除夕" }
        }
        return nil
    }


    /// 某个月里所有有节日或节气的日期，按日期排序。
    static func marks(in month: Date, calendar: Calendar = .current) -> [(date: Date, mark: CalendarDayMark)] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: month)) ?? month
        return range.compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset - 1, to: first) else { return nil }
            let mark = mark(for: date, calendar: calendar)
            return mark.isEmpty ? nil : (date, mark)
        }
    }

    // MARK: - 二十四节气

    static func solarTerm(for date: Date, calendar: Calendar = .current) -> String? {
        let year = calendar.component(.year, from: date)
        let terms = termDates(for: year)
        for (index, termDate) in terms.enumerated() where calendar.isDate(date, inSameDayAs: termDate) {
            return solarTermNames[index]
        }
        return nil
    }

    /// 某一年 24 个节气的交节时刻，按小寒到大寒的顺序。
    private static func termDates(for year: Int) -> [Date] {
        if let cached = termCache[year] { return cached }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        var components = DateComponents()
        components.year = year
        components.month = 1
        components.day = 1
        let start = gregorian.date(from: components) ?? Date(timeIntervalSince1970: 0)

        var result: [Date] = []
        result.reserveCapacity(24)
        for target in solarTermLongitudes {
            result.append(termDate(in: year, startingAt: start, target: target))
        }
        termCache[year] = result
        return result
    }

    private static func termDate(in year: Int, startingAt start: Date, target: Double) -> Date {
        var previous = start
        var previousDelta = signedDelta(sunLongitude(previous), target)
        var found: Date?

        for _ in 1...366 {
            let current = previous.addingTimeInterval(86_400)
            let delta = signedDelta(sunLongitude(current), target)
            if previousDelta <= 0, delta >= 0, delta - previousDelta < 180 {
                var low = previous
                var high = current
                for _ in 0..<36 {
                    let middle = low.addingTimeInterval(high.timeIntervalSince(low) / 2)
                    if signedDelta(sunLongitude(middle), target) < 0 {
                        low = middle
                    } else {
                        high = middle
                    }
                }
                found = low
                break
            }
            previous = current
            previousDelta = delta
        }
        return found ?? start
    }

    /// 太阳视黄经（度），用 Meeus 的低精度公式，误差小于一个交节日。
    private static func sunLongitude(_ date: Date) -> Double {
        let jd = date.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let t = (jd - 2_451_545.0) / 36_525.0
        let meanLongitude = 280.46646 + 36_000.76983 * t + 0.0003032 * t * t
        let meanAnomaly = 357.52911 + 35_999.05029 * t - 0.0001537 * t * t
        let m = meanAnomaly * .pi / 180
        let center = (1.914602 - 0.004817 * t - 0.000014 * t * t) * sin(m)
            + (0.019993 - 0.000101 * t) * sin(2 * m)
            + 0.000289 * sin(3 * m)
        let omega = (125.04 - 1934.136 * t) * .pi / 180
        let longitude = meanLongitude + center - 0.00569 - 0.00478 * sin(omega)
        let normalized = longitude.truncatingRemainder(dividingBy: 360)
        return normalized < 0 ? normalized + 360 : normalized
    }

    /// 把角度差收敛到 -180...180，方便二分找交点。
    private static func signedDelta(_ longitude: Double, _ target: Double) -> Double {
        var delta = (longitude - target).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }
}
