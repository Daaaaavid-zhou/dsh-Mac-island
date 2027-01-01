import AppKit
import EventKit

enum AgendaKind: Equatable {
    case event
    case reminder
}

struct AgendaItem: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let kind: AgendaKind
    /// 提醒没写具体时间时为 false，列表里只显示内容不显示时间。
    let hasTime: Bool

    init(
        id: String,
        title: String,
        start: Date,
        end: Date,
        allDay: Bool,
        kind: AgendaKind = .event,
        hasTime: Bool = true
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        self.kind = kind
        self.hasTime = hasTime
    }
}

/// 读取系统日历里今天的日程。
@MainActor
final class CalendarService: ObservableObject {
    static let shared = CalendarService()

    @Published private(set) var items: [AgendaItem] = []
    @Published private(set) var status: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var reminderStatus: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .reminder)
    /// 月历里选中的那天（零点），默认今天。
    @Published private(set) var selectedDate: Date = Calendar.autoupdatingCurrent.startOfDay(for: Date())
    /// 月历当前显示的那个月（该月 1 号零点），可以翻到别的月份。
    @Published private(set) var displayMonth: Date = {
        let cal = Calendar.autoupdatingCurrent
        return cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
    }()
    /// 当前显示月份里有日程的日期（零点），月历用来画绿色小圆点。
    @Published private(set) var eventDays: Set<Date> = []
    /// 右栏的快速新建日程状态。这台机器只有 CLT，不能用 @State，统一放在这里。
    @Published var isComposing = false
    @Published var draftTitle = ""
    @Published var draftStart = Date()
    @Published var draftEnd = Date()
    @Published private(set) var draftError: String?
    /// 正在编辑的是开始时间还是结束时间；nil 表示没有弹层。
    @Published var draftTimeField: DraftTimeField?
    /// 鼠标悬停的日程行，右侧据此显示垃圾桶。
    @Published var hoveredAgendaID: String?
    /// 删除日程失败时的短提示。
    @Published private(set) var agendaError: String?

    enum DraftTimeField: Equatable {
        case start
        case end
    }

    private lazy var store = EKEventStore()
    private var timer: Timer?
    private var eventItems: [AgendaItem] = []
    private var reminderItems: [AgendaItem] = []
    private var reminderGeneration: UInt64 = 0
    private var lastKnownToday = Calendar.autoupdatingCurrent.startOfDay(for: Date())

    private init() {}

    var authorized: Bool {
        status == .fullAccess || status == .authorized
    }

    var remindersAuthorized: Bool {
        reminderStatus == .fullAccess || reminderStatus == .authorized
    }

    var isToday: Bool {
        Calendar.autoupdatingCurrent.isDateInToday(selectedDate)
    }

    /// 当前显示的月份是不是本月。
    var isCurrentMonth: Bool {
        let cal = Calendar.autoupdatingCurrent
        return cal.isDate(displayMonth, equalTo: Date(), toGranularity: .month)
    }

    var canAddDraft: Bool {
        !draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draftEnd > draftStart
    }

    func hasAgenda(_ date: Date) -> Bool {
        eventDays.contains(Calendar.autoupdatingCurrent.startOfDay(for: date))
    }

    /// 点月历里的某一天。
    func select(_ date: Date) {
        let cal = Calendar.autoupdatingCurrent
        let day = cal.startOfDay(for: date)
        DebugLog.line("calendar.select \(day)")
        if isComposing { IslandWindowController.shared?.endComposerFocus() }
        isComposing = false
        draftError = nil
        hoveredAgendaID = nil
        agendaError = nil
        if let month = cal.date(from: cal.dateComponents([.year, .month], from: day)), month != displayMonth {
            displayMonth = month
        }
        guard day != selectedDate else { return }
        selectedDate = day
        reload()
    }

    /// 翻上/下个月：显示月份跟着变，选中日期落到那个月 1 号，右栏也跟着换。
    func shiftMonth(_ delta: Int) {
        guard delta != 0 else { return }
        let cal = Calendar.autoupdatingCurrent
        guard let target = cal.date(byAdding: .month, value: delta, to: displayMonth) else { return }
        DebugLog.line("calendar.shiftMonth \(delta) -> \(target)")
        if isComposing { IslandWindowController.shared?.endComposerFocus() }
        isComposing = false
        draftError = nil
        hoveredAgendaID = nil
        agendaError = nil
        let day = cal.startOfDay(for: target)
        displayMonth = cal.date(from: cal.dateComponents([.year, .month], from: day)) ?? day
        selectedDate = day
        reload()
    }

    func start() {
        guard timer == nil else { return }
        if status == .notDetermined || reminderStatus == .notDetermined {
            request()
        } else {
            reload()
        }
        // 日程不是秒级数据，5 分钟刷一次足够；系统里改提醒/日程时也会立即刷新。
        let t = Timer(timeInterval: 300, repeats: true) { _ in
            MainActor.assumeIsolated { CalendarService.shared.reload() }
        }
        t.tolerance = 30
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { _ in
            Task { @MainActor in CalendarService.shared.reload() }
        }
    }

    func request() {
        // 后台 accessory app 需要先激活，否则系统权限弹窗可能不出现
        NSApp.activate(ignoringOtherApps: true)
        let group = DispatchGroup()
        if status == .notDetermined {
            group.enter()
            store.requestFullAccessToEvents { [weak self] _, _ in
                Task { @MainActor in
                    self?.status = EKEventStore.authorizationStatus(for: .event)
                    group.leave()
                }
            }
        }
        if reminderStatus == .notDetermined {
            group.enter()
            store.requestFullAccessToReminders { [weak self] _, _ in
                Task { @MainActor in
                    self?.reminderStatus = EKEventStore.authorizationStatus(for: .reminder)
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            Task { @MainActor in self?.reload() }
        }
    }

    func reload() {
        if ProcessInfo.processInfo.environment["ISLAND_AGENDA_DEMO"] == "1" {
            let cal = Calendar.autoupdatingCurrent
            func at(_ hour: Int, _ minute: Int) -> Date {
                cal.date(bySettingHour: hour, minute: minute, second: 0, of: selectedDate) ?? selectedDate
            }
            items = [
                AgendaItem(id: "d1", title: "产品周会", start: at(10, 30), end: at(11, 30), allDay: false),
                AgendaItem(id: "d2", title: "雅思听力模考", start: at(14, 0), end: at(15, 30), allDay: false),
                AgendaItem(id: "d3", title: "交房租", start: at(20, 0), end: at(20, 30), allDay: false)
            ]
            return
        }
        let cal = Calendar.autoupdatingCurrent
        let today = cal.startOfDay(for: Date())
        if today != lastKnownToday {
            if selectedDate == lastKnownToday {
                selectedDate = today
                if let month = cal.date(from: cal.dateComponents([.year, .month], from: today)) {
                    displayMonth = month
                }
            }
            lastKnownToday = today
        }
        hoveredAgendaID = nil
        agendaError = nil
        status = EKEventStore.authorizationStatus(for: .event)
        reminderStatus = EKEventStore.authorizationStatus(for: .reminder)
        DebugLog.line("calendar.reload eventAuth=\(status.rawValue) reminderAuth=\(reminderStatus.rawValue) selected=\(selectedDate)")
        eventItems = loadEventItems()
        publishAgenda()
        reloadReminders()
        reloadMonthAgenda()
        if ForceAgenda.on {
            FileHandle.standardError.write(Data("calendar items=\(items.count) events=\(eventItems.count) reminders=\(reminderItems.count) status=\(status.rawValue)/\(reminderStatus.rawValue)\n".utf8))
        }
    }

    /// 只取选中那天的日程；看今天时隐藏已经结束的会议。
    private func loadEventItems() -> [AgendaItem] {
        guard authorized else { return [] }
        let now = Date()
        let cal = Calendar.autoupdatingCurrent
        let dayStart = selectedDate
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
        let showingToday = isToday
        return store.events(matching: predicate)
            .filter { !showingToday || $0.endDate > now.addingTimeInterval(-60) }
            .compactMap { event -> AgendaItem? in
                let title = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return nil }
                return AgendaItem(
                    id: event.eventIdentifier ?? UUID().uuidString,
                    title: title,
                    start: event.startDate,
                    end: event.endDate,
                    allDay: event.isAllDay,
                    kind: .event,
                    hasTime: !event.isAllDay
                )
            }
            .sorted {
                if $0.start == $1.start { return $0.id < $1.id }
                return $0.start < $1.start
            }
            .prefix(5)
            .map { $0 }
    }

    /// 提醒是 EventKit 的另一类实体：未完成的提醒按到期日加入当天时间轴。
    /// 有时间的提醒只在今天到点后出现；没时间的提醒只显示内容，不显示时间。
    private func reloadReminders() {
        reminderGeneration &+= 1
        let generation = reminderGeneration
        guard remindersAuthorized else {
            reminderItems = []
            publishAgenda()
            return
        }
        let day = selectedDate
        let showingToday = isToday
        let predicate = store.predicateForReminders(in: nil)
        store.fetchReminders(matching: predicate) { [weak self] reminders in
            Task { @MainActor in
                guard let self, generation == self.reminderGeneration, self.selectedDate == day else { return }
                self.reminderItems = (reminders ?? []).compactMap {
                    self.agendaItem(from: $0, day: day, showingToday: showingToday)
                }
                self.publishAgenda()
            }
        }
    }

    private func agendaItem(from reminder: EKReminder, day: Date, showingToday: Bool) -> AgendaItem? {
        guard !reminder.isCompleted else { return nil }
        let cal = Calendar.autoupdatingCurrent
        let now = Date()
        var start = day
        var asDateOnly = true

        if let comps = reminder.dueDateComponents,
           let year = comps.year, let month = comps.month, let dayOfMonth = comps.day,
           let dueDay = cal.date(from: DateComponents(year: year, month: month, day: dayOfMonth)) {
            guard cal.isDate(dueDay, inSameDayAs: day) else { return nil }
            let hasTime = comps.hour != nil || comps.minute != nil
            asDateOnly = !hasTime
            if hasTime {
                start = cal.date(bySettingHour: comps.hour ?? 0,
                                 minute: comps.minute ?? 0,
                                 second: comps.second ?? 0,
                                 of: dueDay) ?? dueDay
                // 当天到点后才显示，避免一整天把未来提醒顶在最上面。
                if showingToday && start > now.addingTimeInterval(60) { return nil }
            } else {
                start = cal.startOfDay(for: dueDay)
            }
        } else {
            // 完全没写日期的提醒只在今天列出来，且没有时间。
            guard showingToday else { return nil }
            start = day.addingTimeInterval(86_340)
        }

        let title = (reminder.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return AgendaItem(
            id: reminder.calendarItemIdentifier,
            title: title,
            start: start,
            end: start,
            allDay: asDateOnly,
            kind: .reminder,
            hasTime: !asDateOnly
        )
    }

    private func publishAgenda() {
        items = (eventItems + reminderItems).sorted { lhs, rhs in
            if lhs.start == rhs.start {
                if lhs.kind != rhs.kind { return lhs.kind == .event }
                if lhs.title != rhs.title { return lhs.title < rhs.title }
                return lhs.id < rhs.id
            }
            return lhs.start < rhs.start
        }
    }

    // MARK: - 快速新建日程

    func beginCompose() {
        guard authorized else {
            if status == .notDetermined { request() } else { openSettings() }
            return
        }
        draftTitle = ""
        draftError = nil
        draftStart = defaultDraftStart()
        draftEnd = draftStart.addingTimeInterval(3600)
        draftTimeField = nil
        hoveredAgendaID = nil
        agendaError = nil
        isComposing = true
        IslandWindowController.shared?.focusComposer()
        DebugLog.line("calendar.compose date=\(selectedDate)")
    }

    func cancelCompose() {
        isComposing = false
        draftTitle = ""
        draftError = nil
        draftTimeField = nil
        IslandWindowController.shared?.endComposerFocus()
    }

    func addDraft() {
        guard authorized else { return }
        let title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            draftError = "请输入日程标题"
            return
        }
        guard draftEnd > draftStart else {
            draftError = "结束时间需要晚于开始时间"
            return
        }
        guard let target = store.defaultCalendarForNewEvents
            ?? store.calendars(for: .event).first(where: { $0.allowsContentModifications }) else {
            draftError = "没有可写入的日历"
            return
        }

        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = draftStart
        event.endDate = draftEnd
        event.calendar = target
        do {
            try store.save(event, span: .thisEvent)
            DebugLog.line("calendar.add \(title) \(draftStart)")
            isComposing = false
            draftTitle = ""
            draftError = nil
            draftTimeField = nil
            IslandWindowController.shared?.endComposerFocus()
            reload()
        } catch {
            draftError = error.localizedDescription
            DebugLog.line("calendar.add failed \(error.localizedDescription)")
        }
    }

    /// 点行尾垃圾桶直接删掉这条日程/提醒，不再二次确认。
    func delete(_ item: AgendaItem) {
        guard authorized || remindersAuthorized else { return }
        hoveredAgendaID = nil
        agendaError = nil
        switch item.kind {
        case .event:
            guard let event = store.event(withIdentifier: item.id) else {
                reload()
                agendaError = "这条日程已经不存在"
                return
            }
            do {
                try store.remove(event, span: .thisEvent, commit: true)
                DebugLog.line("calendar.delete event \(item.title)")
                reload()
            } catch {
                agendaError = "删除失败：\(error.localizedDescription)"
                DebugLog.line("calendar.delete event failed \(error.localizedDescription)")
            }
        case .reminder:
            guard let reminder = store.calendarItem(withIdentifier: item.id) as? EKReminder else {
                reload()
                agendaError = "这条提醒已经不存在"
                return
            }
            do {
                try store.remove(reminder, commit: true)
                DebugLog.line("calendar.delete reminder \(item.title)")
                reload()
            } catch {
                agendaError = "删除提醒失败：\(error.localizedDescription)"
                DebugLog.line("calendar.delete reminder failed \(error.localizedDescription)")
            }
        }
    }

    func setHoveredAgenda(_ id: String?) {
        if hoveredAgendaID != id { hoveredAgendaID = id }
    }

    private func defaultDraftStart() -> Date {
        let cal = Calendar.autoupdatingCurrent
        if cal.isDateInToday(selectedDate) {
            let now = Date()
            var hour = cal.component(.hour, from: now)
            if cal.component(.minute, from: now) > 0 { hour += 1 }
            hour = min(hour, 23)
            return cal.date(bySettingHour: hour, minute: 0, second: 0, of: selectedDate) ?? selectedDate
        }
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: selectedDate) ?? selectedDate
    }

    /// 月历上的小绿点：只看当前显示月份里的定时日程，全天节假日事件不参与。
    private func reloadMonthAgenda() {
        guard authorized else {
            if !eventDays.isEmpty { eventDays = [] }
            return
        }
        let cal = Calendar.autoupdatingCurrent
        guard
            let start = cal.date(from: cal.dateComponents([.year, .month], from: displayMonth)),
            let end = cal.date(byAdding: .month, value: 1, to: start)
        else { return }
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        var days = Set<Date>()
        for event in events where !event.isAllDay {
            let title = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            days.insert(cal.startOfDay(for: event.startDate))
        }
        eventDays = days
    }

    /// 被拒绝时跳系统设置里的日历隐私页。
    func openSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!
        NSWorkspace.shared.open(url)
    }
}

/// 调试开关：强制右半边显示日程（不用真的停止播放）。
enum ForceAgenda {
    static let on = ProcessInfo.processInfo.environment["ISLAND_FORCE_AGENDA"] == "1"
}
