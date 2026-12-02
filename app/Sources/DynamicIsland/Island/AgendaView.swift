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

    private static let dayOnly: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "d"
        return f
    }()

    /// 看的是今天就叫"今日日程"，别的日子直接写日期。
    private var dayTitle: String {
        let base = calendar.isToday ? "今日日程" : Self.dayFormat.string(from: calendar.selectedDate)
        guard let mark = ChineseCalendarMarks.mark(for: calendar.selectedDate).label else { return base }
        return "\(base) · \(mark)"
    }

    /// 当前显示月份里的节日整段假期与节气，节日用起止日期表示。
    private var monthMarkLine: String? {
        let marks = ChineseCalendarMarks.monthMarks(in: calendar.displayMonth)
        guard !marks.isEmpty else { return nil }
        return marks.prefix(4).map { item in
            let start = Self.monthDay.string(from: item.start)
            guard item.isHoliday, !Calendar.current.isDate(item.start, inSameDayAs: item.end) else {
                return "\(item.name) \(start)"
            }
            let sameMonth = Calendar.current.isDate(item.start, equalTo: item.end, toGranularity: .month)
            let end = sameMonth ? Self.dayOnly.string(from: item.end) : Self.monthDay.string(from: item.end)
            return "\(item.name) \(start)–\(end)"
        }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if calendar.isComposing {
                composer
            } else {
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

                // 右栏剩余空白：点一下就在选中的那天快速新建日程。
                Spacer(minLength: 0)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { calendar.beginCompose() }
                    .help("点击空白处添加日程")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "calendar")
                .font(.system(size: 9.5, weight: .semibold))
            Text(dayTitle)
                .font(.system(size: 9.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Button {
                calendar.beginCompose()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.42))
            .help("新建日程")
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
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 9, weight: .semibold))
                Text("新建日程 · \(Self.dayFormat.string(from: calendar.selectedDate))")
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("取消") { calendar.cancelCompose() }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .foregroundStyle(.white.opacity(0.42))

            TextField("日程标题", text: $calendar.draftTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
                .onSubmit { calendar.addDraft() }

            HStack(spacing: 6) {
                DatePicker("", selection: $calendar.draftStart, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .datePickerStyle(.field)
                    .font(.system(size: 9.5))
                    .frame(width: 70)
                Text("– \(Self.clock.string(from: calendar.draftEnd))")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.35))
                Spacer(minLength: 2)
                Button("添加") { calendar.addDraft() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(Color.white.opacity(calendar.canAddDraft ? 0.9 : 0.12))
                    )
                    .foregroundStyle(calendar.canAddDraft ? Color.black : Color.white.opacity(0.35))
                    .disabled(!calendar.canAddDraft)
            }

            if let error = calendar.draftError {
                Text(error)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}
