import SwiftUI

/// 日历板块的左栏：当月月历。今天带描边，选中日反白，点一天右栏就列那天的日程。
struct MonthCalendarView: View {
    @ObservedObject var calendar: CalendarService = CalendarService.shared

    private static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
    private static let monthFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(Self.monthFormat.string(from: calendar.selectedDate))
                    .font(.system(size: 9.5, weight: .semibold))
                Spacer(minLength: 0)
                if !calendar.isToday {
                    Button("回到今天") {
                        calendar.select(Date())
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                }
            }
            .foregroundStyle(.white.opacity(0.32))
            .padding(.bottom, 6)

            HStack(spacing: 0) {
                ForEach(Self.weekdays, id: \.self) { name in
                    Text(name)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.24))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 3)

            VStack(spacing: 1) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, day in
                            if let day {
                                dayCell(day)
                            } else {
                                Color.clear.frame(height: 16)
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func dayCell(_ day: Date) -> some View {
        let cal = Calendar.current
        let isToday = cal.isDateInToday(day)
        let isSelected = cal.isDate(day, inSameDayAs: calendar.selectedDate)
        return Button {
            calendar.select(day)
        } label: {
            Text("\(cal.component(.day, from: day))")
                .font(.system(size: 9, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.black : Color.white.opacity(isToday ? 0.95 : 0.62))
                .frame(maxWidth: .infinity)
                .frame(height: 16)
                .background(
                    Circle()
                        .fill(Color.white.opacity(isSelected ? 0.92 : 0))
                        .frame(width: 16, height: 16)
                )
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(isToday && !isSelected ? 0.45 : 0), lineWidth: 1)
                        .frame(width: 16, height: 16)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 当月按周一开头切成若干行（最多 6 行）。
    private var rows: [[Date?]] {
        let cal = Calendar.current
        guard
            let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: calendar.selectedDate)),
            let dayRange = cal.range(of: .day, in: .month, for: monthStart)
        else { return [] }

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
