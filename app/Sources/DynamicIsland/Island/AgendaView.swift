import SwiftUI

/// 无媒体播放时，右半边显示今日日程。
struct AgendaView: View {
    @ObservedObject var calendar: CalendarService = CalendarService.shared

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEE"
        return f
    }()

    private static let monthDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M/d"
        return f
    }()

    /// 看的是今天就叫"今日日程"，别的日子直接写日期。
    private var dayTitle: String {
        let base = calendar.isToday ? "今日日程" : Self.dayFormat.string(from: calendar.selectedDate)
        guard let mark = ChineseCalendarMarks.mark(for: calendar.selectedDate).label else { return base }
        return "\(base) · \(mark)"
    }

    /// 当前显示月份里的节日与节气，直接列在右栏顶部，月历格子里再用颜色标出。
    private var monthMarkLine: String? {
        let marks = ChineseCalendarMarks.marks(in: calendar.displayMonth)
        guard !marks.isEmpty else { return nil }
        return marks.prefix(4).map { item in
            "\(item.mark.label ?? "") \(Self.monthDay.string(from: item.date))"
        }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(dayTitle)
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !calendar.authorized {
                    Button(calendar.status == .notDetermined ? "允许访问" : "去设置") {
                        if calendar.status == .notDetermined { calendar.request() } else { calendar.openSettings() }
                    }
                    .buttonStyle(.plain)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .foregroundStyle(.white.opacity(0.32))
            .padding(.bottom, 6)

            if let monthMarkLine {
                Text(monthMarkLine)
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.bottom, 7)
            }

            if !calendar.authorized {
                Text(calendar.status == .notDetermined ? "授权后这里会列出今天的会议与提醒" : "在系统设置的隐私与安全性里允许日历访问")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.28))
                    .fixedSize(horizontal: false, vertical: true)
            } else if calendar.items.isEmpty {
                Text(calendar.isToday ? "今天没有更多安排" : "这天没有安排")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.28))
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(calendar.items) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(item.allDay ? "全天" : Self.clock.string(from: item.start))
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.35))
                                .frame(width: 32, alignment: .leading)
                            Text(item.title)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
