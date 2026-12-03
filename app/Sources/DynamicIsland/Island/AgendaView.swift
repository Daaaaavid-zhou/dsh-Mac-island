import AppKit
import SwiftUI

/// 无媒体播放时，右半边显示今日日程。
@MainActor
final class AgendaDisclosure: ObservableObject {
    static let shared = AgendaDisclosure()
    @Published var expanded = false
    private init() {}
}

struct AgendaView: View {
    @ObservedObject var calendar: CalendarService = CalendarService.shared
    @ObservedObject private var disclosure = AgendaDisclosure.shared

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
                    // 整个标题以下都是新建入口；已有日程的行/删除按钮会盖在它上面。
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { calendar.beginCompose() }
                        .help("点击这里添加日程")
                }

                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 内容只占自己的高度，下面空白留给背景的新建手势。
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if calendar.isComposing {
                composer
                if calendar.draftTimeField == nil {
                    existingItems
                }
            } else if !calendar.authorized && !calendar.remindersAuthorized {
                Text(calendar.status == .notDetermined || calendar.reminderStatus == .notDetermined
                     ? "授权后这里会列出今天的会议与提醒"
                     : "在系统设置的隐私与安全性里允许日历和提醒访问")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.30))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
                    .allowsHitTesting(false)
            } else if calendar.items.isEmpty {
                Text(calendar.isToday ? "今日没有更多安排，点击以添加" : "这天没有安排，点击以添加")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.38))
                    .padding(.top, 3)
                    .allowsHitTesting(false)
            } else {
                existingItems
            }

            if let error = calendar.agendaError {
                Text(error)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.orange.opacity(0.85))
                    .lineLimit(1)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func timeLabel(for item: AgendaItem) -> String {
        if item.kind == .reminder && !item.hasTime { return "" }
        return item.allDay ? "全天" : Self.clock.string(from: item.start)
    }

    private var existingItems: some View {
        let visible = disclosure.expanded ? calendar.items : Array(calendar.items.prefix(3))
        return VStack(alignment: .leading, spacing: 3) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(visible) { item in
                        agendaRow(item)
                    }
                }
                .padding(.top, calendar.isComposing ? 9 : 2)
            }
            .frame(maxWidth: .infinity, maxHeight: 82, alignment: .topLeading)

            if calendar.items.count > 3 {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        disclosure.expanded.toggle()
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(disclosure.expanded ? "收起" : "展开全部 \(calendar.items.count) 条")
                            .font(.system(size: 9, weight: .medium))
                        Image(systemName: disclosure.expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 7.5, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.36))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func agendaRow(_ item: AgendaItem) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(timeLabel(for: item))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.35))
                .frame(width: 32, alignment: .leading)

            if item.kind == .reminder {
                Image(systemName: "bell.fill")
                    .font(.system(size: 7.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.28))
            }

            Text(item.title)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: 2)

            if calendar.hoveredAgendaID == item.id {
                Button {
                    calendar.delete(item)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 9.5, weight: .medium))
                        .frame(width: 13, height: 13)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.48))
                .help(item.kind == .reminder ? "删除提醒（同步到提醒事项）" : "删除日程")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering in
            calendar.setHoveredAgenda(hovering ? item.id : nil)
        }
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
                        .frame(width: 14, height: 14)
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
                            .frame(width: 14, height: 14)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(calendar.canAddDraft ? Color.white.opacity(0.88) : Color.white.opacity(0.16))
                    .disabled(!calendar.canAddDraft)
                    .help("添加日程")
                }

                if let field = calendar.draftTimeField {
                    timeEditor(field)
                        .padding(.top, 1)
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

    /// 点时间只切换内联选择器；选择器完全画在右栏里，不会伸出岛的下边界。
    private func timeButton(_ field: CalendarService.DraftTimeField) -> some View {
        let date = field == .start ? calendar.draftStart : calendar.draftEnd
        return Button {
            calendar.draftTimeField = calendar.draftTimeField == field ? nil : field
        } label: {
            Text(Self.clock.string(from: date))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(calendar.draftTimeField == field ? .white : .white.opacity(0.72))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("修改时间")
    }

    /// 上下滚动/拖动的双滚轮，完全画在右栏里，不会伸出岛的下边界。
    private func timeEditor(_ field: CalendarService.DraftTimeField) -> some View {
        let date = draftDate(field)
        let hour = Calendar.current.component(.hour, from: date)
        let minute = Calendar.current.component(.minute, from: date)
        return HStack(spacing: 1) {
            wheelColumn(value: hour, range: 0...23) { delta in
                setDraftTime(field, hour: (hour + delta + 24) % 24)
            }
            Text(":")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
            wheelColumn(value: minute, range: 0...59) { delta in
                setDraftTime(field, minute: (minute + delta + 60) % 60)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.black.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .preferredColorScheme(.dark)
    }

    /// 三行滚轮外观：上一条、当前值、下一条；手指/鼠标上下划一格改一格。
    private func wheelColumn(value: Int, range: ClosedRange<Int>, onStep: @escaping (Int) -> Void) -> some View {
        let previous = value == range.lowerBound ? range.upperBound : value - 1
        let next = value == range.upperBound ? range.lowerBound : value + 1
        return VStack(spacing: 1) {
            Text(String(format: "%02d", previous))
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.25))
            Text(String(format: "%02d", value))
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(.white)
                .frame(height: 20)
            Text(String(format: "%02d", next))
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.25))
        }
        .frame(width: 34, height: 54)
        .contentShape(Rectangle())
        .overlay {
            ScrollStepView { delta in
                onStep(delta)
            }
        }
        .help("上下滑动调整")
    }

    private func draftDate(_ field: CalendarService.DraftTimeField) -> Date {
        field == .start ? calendar.draftStart : calendar.draftEnd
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
            if !calendar.authorized || !calendar.remindersAuthorized {
                Button(calendar.status == .notDetermined || calendar.reminderStatus == .notDetermined ? "允许访问" : "去设置") {
                    if calendar.status == .notDetermined || calendar.reminderStatus == .notDetermined { calendar.request() } else { calendar.openSettings() }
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
/// 透明的滚动/拖拽捕获层：鼠标滚轮和上下拖动都转成 ±1。
private struct ScrollStepView: NSViewRepresentable {
    var onStep: (Int) -> Void

    func makeNSView(context: Context) -> ScrollStepNSView {
        let view = ScrollStepNSView()
        view.onStep = onStep
        return view
    }

    func updateNSView(_ nsView: ScrollStepNSView, context: Context) {
        nsView.onStep = onStep
    }
}

private final class ScrollStepNSView: NSView {
    var onStep: ((Int) -> Void)?
    private var lastY: CGFloat?
    private var accumulated: CGFloat = 0

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY * 8
        accumulated += delta
        if abs(accumulated) >= 7 {
            onStep?(accumulated > 0 ? 1 : -1)
            accumulated = 0
        }
    }

    override func mouseDown(with event: NSEvent) {
        lastY = convert(event.locationInWindow, from: nil).y
        accumulated = 0
    }

    override func mouseDragged(with event: NSEvent) {
        guard let lastY else { return }
        let y = convert(event.locationInWindow, from: nil).y
        accumulated += y - lastY
        self.lastY = y
        if abs(accumulated) >= 10 {
            onStep?(accumulated > 0 ? 1 : -1)
            accumulated = 0
        }
    }

    override func mouseUp(with event: NSEvent) {
        lastY = nil
        accumulated = 0
    }
}