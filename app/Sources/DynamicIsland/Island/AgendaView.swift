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

    /// 看的是今天就叫"今日日程"，别的日子直接写日期。
    private var dayTitle: String {
        calendar.isToday ? "今日日程" : Self.dayFormat.string(from: calendar.selectedDate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            ZStack(alignment: .topLeading) {
                if !calendar.isComposing {
                    // 整个标题以下都是新建入口，不再只靠最下面那条空白。
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { calendar.beginCompose() }
                        .help("点击这里添加日程")
                }

                content
                    .allowsHitTesting(calendar.isComposing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if calendar.isComposing {
                composer
                existingItems
            } else if !calendar.authorized {
                Text(calendar.status == .notDetermined ? "授权后这里会列出今天的会议与提醒" : "在系统设置的隐私与安全性里允许日历访问")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.30))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
            } else if calendar.items.isEmpty {
                Text(calendar.isToday ? "今日没有更多安排，点击以添加" : "这天没有安排，点击以添加")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.38))
                    .padding(.top, 3)
            } else {
                existingItems
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var existingItems: some View {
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
        .padding(.top, calendar.isComposing ? 9 : 2)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                ZStack(alignment: .leading) {
                    if calendar.draftTitle.isEmpty {
                        Text("新建日程")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.34))
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $calendar.draftTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .onSubmit { calendar.addDraft() }
                }

                Spacer(minLength: 4)

                Button {
                    calendar.cancelCompose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .semibold))
                        .frame(width: 13, height: 13)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.38))
                .help("取消")
            }

            if !calendar.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.35))

                    timeButton(.start)
                    Text("–")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.28))
                    timeButton(.end)

                    Spacer(minLength: 2)

                    Button {
                        calendar.addDraft()
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(calendar.canAddDraft ? Color.white.opacity(0.88) : Color.white.opacity(0.16))
                    .disabled(!calendar.canAddDraft)
                    .help("添加日程")
                }
            }

            if let error = calendar.draftError {
                Text(error)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            } else if calendar.draftEnd <= calendar.draftStart {
                Text("结束时间需要晚于开始时间")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        }
        .onChange(of: calendar.draftStart) { _, newStart in
            if calendar.draftEnd <= newStart {
                calendar.draftEnd = newStart.addingTimeInterval(3600)
            }
        }
    }

    private func timeButton(_ field: CalendarService.DraftTimeField) -> some View {
        let date = field == .start ? calendar.draftStart : calendar.draftEnd
        return Button {
            calendar.draftTimeField = field
        } label: {
            Text(Self.clock.string(from: date))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.72))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("修改时间")
        .popover(isPresented: popoverBinding(for: field), arrowEdge: .bottom) {
            VStack(spacing: 9) {
                HStack(spacing: 1) {
                    Menu {
                        ForEach(0..<24, id: \.self) { hour in
                            Button(String(format: "%02d", hour)) {
                                setDraftTime(field, hour: hour)
                            }
                        }
                    } label: {
                        Text(String(format: "%02d", Calendar.current.component(.hour, from: draftDate(field))))
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    Text(":")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Menu {
                        ForEach(minuteChoices(field), id: \.self) { minute in
                            Button(String(format: "%02d", minute)) {
                                setDraftTime(field, minute: minute)
                            }
                        }
                    } label: {
                        Text(String(format: "%02d", Calendar.current.component(.minute, from: draftDate(field))))
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                Button("完成") { calendar.draftTimeField = nil }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .preferredColorScheme(.dark)
        }
    }

    private func draftDate(_ field: CalendarService.DraftTimeField) -> Date {
        field == .start ? calendar.draftStart : calendar.draftEnd
    }

    /// 分钟菜单按 5 分钟一格，当前分钟不在格点上时也保留，避免选中项丢失。
    private func minuteChoices(_ field: CalendarService.DraftTimeField) -> [Int] {
        var values = Array(stride(from: 0, to: 60, by: 5))
        let current = Calendar.current.component(.minute, from: draftDate(field))
        if !values.contains(current) {
            values.append(current)
            values.sort()
        }
        return values
    }

    private func setDraftTime(_ field: CalendarService.DraftTimeField, hour: Int? = nil, minute: Int? = nil) {
        let cal = Calendar.current
        let current = draftDate(field)
        var parts = cal.dateComponents([.year, .month, .day, .hour, .minute], from: current)
        if let hour { parts.hour = hour }
        if let minute { parts.minute = minute }
        guard let updated = cal.date(from: parts) else { return }
        if field == .start {
            calendar.draftStart = updated
        } else {
            calendar.draftEnd = updated
        }
    }

    private func popoverBinding(for field: CalendarService.DraftTimeField) -> Binding<Bool> {
        Binding(
            get: { calendar.draftTimeField == field },
            set: { shown in
                if !shown, calendar.draftTimeField == field { calendar.draftTimeField = nil }
            }
        )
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
}
