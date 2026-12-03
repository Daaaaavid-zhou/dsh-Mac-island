import SwiftUI

/// 日历板块的左栏：月历。今天带描边，选中日反白，点一天右栏就列那天的日程；左右箭头翻月份。
struct MonthCalendarView: View {
    @ObservedObject var calendar: CalendarService = CalendarService.shared
    /// 日历收起态只有 126pt，月历用更矮的行高塞进面板。
    var compact: Bool = false

    private static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    private static let monthFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月"
        return f
    }()
    private static let holidayTint = Color(red: 0.96, green: 0.62, blue: 0.45)
    /// 月历里「有日程」的绿色小点，和节假日的橙色分开。
    private static let agendaTint = Color(red: 0.54, green: 0.86, blue: 0.66)
    private static let monthYearFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy年M月"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "calendar")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(monthTitle)
                    .font(.system(size: 9.5, weight: .semibold))
                    .fixedSize()
                Spacer(minLength: 2)
                if !calendar.isCurrentMonth {
                    Button("今天") {
                        calendar.select(Date())
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                }
                navButton("chevron.left", delta: -1, help: "上个月")
                navButton("chevron.right", delta: 1, help: "下个月")
            }
            .foregroundStyle(.white.opacity(0.32))
            .padding(.bottom, compact ? 2 : 4)

            HStack(spacing: 0) {
                ForEach(Self.weekdays, id: \.self) { name in
                    Text(name)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.24))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, compact ? 1 : 2)

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, day in
                            if let day {
                                dayCell(day)
                            } else {
                                Color.clear.frame(height: cellHeight)
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var cellHeight: CGFloat { compact ? 13.2 : 17 }
    private var numberHeight: CGFloat { compact ? 11 : 14 }
    private var circleSize: CGFloat { compact ? 12 : 14 }

    private var monthTitle: String {
        let cal = Calendar.current
        let year = cal.component(.year, from: calendar.displayMonth)
        let nowYear = cal.component(.year, from: Date())
        let f = year == nowYear ? Self.monthFormat : Self.monthYearFormat
        return f.string(from: calendar.displayMonth)
    }

    private func navButton(_ systemName: String, delta: Int, help: String) -> some View {
        Button {
            calendar.shiftMonth(delta)
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 8.5, weight: .semibold))
                .frame(width: 14, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.42))
        .help(help)
    }

    private func dayCell(_ day: Date) -> some View {
        let cal = Calendar.current
        let isToday = cal.isDateInToday(day)
        let isSelected = cal.isDate(day, inSameDayAs: calendar.selectedDate)
        let mark = ChineseCalendarMarks.mark(for: day)
        let hasAgenda = calendar.hasAgenda(day)
        // 节气不再单独上色，只保留法定节假日的橙色；有日程的日子在底部加绿点。
        let markTint: Color? = mark.holiday != nil ? Self.holidayTint : nil
        let help = [mark.label, hasAgenda ? "有日程" : nil].compactMap { $0 }.joined(separator: " · ")
        return Button {
            calendar.select(day)
        } label: {
            VStack(spacing: 0) {
                Text("\(cal.component(.day, from: day))")
                    .font(.system(size: compact ? 8.5 : 9, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.black : (isToday ? Color.white : (markTint ?? Color.white.opacity(0.62))))
                    .frame(maxWidth: .infinity)
                    .frame(height: numberHeight)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(isSelected ? 0.92 : 0))
                            .frame(width: circleSize, height: circleSize)
                    )
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(isToday && !isSelected ? 0.45 : 0), lineWidth: 1)
                            .frame(width: circleSize, height: circleSize)
                    )
                // 日程点单独占一行，往下挪开数字的基线。
                Circle()
                    .fill(Self.agendaTint)
                    .frame(width: 3, height: compact ? 2.2 : 3)
                    .frame(height: compact ? 2.2 : 3)
                    .opacity(hasAgenda ? 1 : 0)
            }
            .frame(height: cellHeight)
            .contentShape(Rectangle())
            .help(help)
        }
        .buttonStyle(.plain)
    }

    /// 当前显示的月份按周一开头切成若干行。
    private var rows: [[Date?]] {
        let cal = Calendar.current
        guard
            let dayRange = cal.range(of: .day, in: .month, for: calendar.displayMonth)
        else { return [] }
        let monthStart = calendar.displayMonth

        let firstWeekday = cal.component(.weekday, from: monthStart) // 1 = 周日
        let leading = (firstWeekday + 5) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        for offset in 0..<dayRange.count {
            cells.append(cal.date(byAdding: .day, value: offset, to: monthStart))
        }
        while cells.count % 7 != 0 { cells.append(nil) }

        var out: [[Date?]] = []
        var index = 0
        while index < cells.count {
            out.append(Array(cells[index..<min(index + 7, cells.count)]))
            index += 7
        }
        return out
    }
}