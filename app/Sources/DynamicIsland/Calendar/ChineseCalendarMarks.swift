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

/// 右栏顶部「本月节日 / 节气」的一行：节日用起止日期表示整段假期。
struct CalendarMonthMark: Equatable {
    let start: Date
    let end: Date
    let name: String
    let isHoliday: Bool
}

/// 离线计算中国节日和二十四节气，不依赖网络或系统日历内容。
enum ChineseCalendarMarks {
    private struct HolidayPeriod {
        let name: String
        let start: DateComponents
        let end: DateComponents
    }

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

    /// 国务院办公厅公布的放假日期，只收录 2026、2027 两年。
    /// 调休上班日不标成节假日色块，避免和真正的休息日混淆。
    private static let officialHolidays: [HolidayPeriod] = [
        // 2026
        HolidayPeriod(name: "元旦", start: components(2026, 1, 1), end: components(2026, 1, 3)),
        HolidayPeriod(name: "春节", start: components(2026, 2, 15), end: components(2026, 2, 23)),
        HolidayPeriod(name: "清明节", start: components(2026, 4, 4), end: components(2026, 4, 6)),
        HolidayPeriod(name: "劳动节", start: components(2026, 5, 1), end: components(2026, 5, 5)),
        HolidayPeriod(name: "端午节", start: components(2026, 6, 19), end: components(2026, 6, 21)),
        HolidayPeriod(name: "中秋节", start: components(2026, 9, 25), end: components(2026, 9, 27)),
        HolidayPeriod(name: "国庆节", start: components(2026, 10, 1), end: components(2026, 10, 7)),
        // 2027
        HolidayPeriod(name: "元旦", start: components(2027, 1, 1), end: components(2027, 1, 3)),
        HolidayPeriod(name: "春节", start: components(2027, 2, 5), end: components(2027, 2, 13)),
        HolidayPeriod(name: "清明节", start: components(2027, 4, 3), end: components(2027, 4, 5)),
        HolidayPeriod(name: "劳动节", start: components(2027, 5, 1), end: components(2027, 5, 5)),
        HolidayPeriod(name: "端午节", start: components(2027, 6, 9), end: components(2027, 6, 9)),
        HolidayPeriod(name: "中秋节", start: components(2027, 9, 15), end: components(2027, 9, 15)),
        HolidayPeriod(name: "国庆节", start: components(2027, 10, 1), end: components(2027, 10, 7))
    ]

    private static var termCache: [Int: [Date]] = [:]

    static func mark(for date: Date, calendar: Calendar = .current) -> CalendarDayMark {
        let holiday = holiday(for: date, calendar: calendar)
        var solar = solarTerm(for: date, calendar: calendar)
        // 清明既是节气也是法定节日，用节日名标记一次。
        if solar == "清明" { solar = nil }
        return CalendarDayMark(holiday: holiday, solarTerm: solar)
    }

    // MARK: - 节日

    static func holiday(for date: Date, calendar: Calendar = .current) -> String? {
        if let official = officialHoliday(for: date, calendar: calendar) {
            return official.name
        }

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

    private static func officialHoliday(for date: Date, calendar: Calendar) -> HolidayPeriod? {
        let day = calendar.startOfDay(for: date)
        for period in officialHolidays {
            guard
                let start = calendar.date(from: period.start),
                let end = calendar.date(from: period.end),
                let dayAfterEnd = calendar.date(byAdding: .day, value: 1, to: end)
            else { continue }
            if day >= calendar.startOfDay(for: start), day < dayAfterEnd {
                return period
            }
        }
        return nil
    }

    /// 某个月里需要列出的节日整段假期与节气；节日只出现一次，并带起止日期。
    static func monthMarks(in month: Date, calendar: Calendar = .current) -> [CalendarMonthMark] {
        guard
            let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: month)),
            let nextMonth = calendar.date(byAdding: .month, value: 1, to: monthStart),
            let monthEnd = calendar.date(byAdding: .day, value: -1, to: nextMonth)
        else { return [] }

        var result: [CalendarMonthMark] = []
        for period in officialHolidays {
            guard
                let rawStart = calendar.date(from: period.start),
                let rawEnd = calendar.date(from: period.end)
            else { continue }
            let start = max(calendar.startOfDay(for: rawStart), calendar.startOfDay(for: monthStart))
            let end = min(calendar.startOfDay(for: rawEnd), calendar.startOfDay(for: monthEnd))
            guard start <= end else { continue }
            result.append(CalendarMonthMark(start: start, end: end, name: period.name, isHoliday: true))
        }

        let year = calendar.component(.year, from: monthStart)
        for (index, termDate) in termDates(for: year).enumerated() {
            guard
                calendar.isDate(termDate, equalTo: monthStart, toGranularity: .month),
                holiday(for: termDate, calendar: calendar) == nil
            else { continue }
            let day = calendar.startOfDay(for: termDate)
            result.append(CalendarMonthMark(start: day, end: day, name: solarTermNames[index], isHoliday: false))
        }

        return result.sorted { lhs, rhs in
            if lhs.start == rhs.start { return lhs.isHoliday && !rhs.isHoliday }
            return lhs.start < rhs.start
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

    private static func components(_ year: Int, _ month: Int, _ day: Int) -> DateComponents {
        var value = DateComponents()
        value.year = year
        value.month = month
        value.day = day
        return value
    }
}
