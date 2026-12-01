import AppKit
import EventKit

struct AgendaItem: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
}

/// 读取系统日历里今天的日程。
@MainActor
final class CalendarService: ObservableObject {
    static let shared = CalendarService()

    @Published private(set) var items: [AgendaItem] = []
    @Published private(set) var status: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    /// 月历里选中的那天（零点），默认今天。
    @Published private(set) var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    /// 月历当前显示的那个月（该月 1 号零点），可以翻到别的月份。
    @Published private(set) var displayMonth: Date = {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
    }()

    private lazy var store = EKEventStore()
    private var timer: Timer?

    private init() {}

    var authorized: Bool {
        status == .fullAccess || status == .authorized
    }

    var isToday: Bool {
        Calendar.current.isDateInToday(selectedDate)
    }

    /// 当前显示的月份是不是本月。
    var isCurrentMonth: Bool {
        let cal = Calendar.current
        return cal.isDate(displayMonth, equalTo: Date(), toGranularity: .month)
    }

    /// 点月历里的某一天。
    func select(_ date: Date) {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        DebugLog.line("calendar.select \(day)")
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
        let cal = Calendar.current
        guard let target = cal.date(byAdding: .month, value: delta, to: displayMonth) else { return }
        DebugLog.line("calendar.shiftMonth \(delta) -> \(target)")
        let day = cal.startOfDay(for: target)
        displayMonth = cal.date(from: cal.dateComponents([.year, .month], from: day)) ?? day
        selectedDate = day
        reload()
    }

    func start() {
        guard timer == nil else { return }
        if status == .notDetermined { request() } else { reload() }
        // 日程不是秒级数据，5 分钟刷一次足够
        let t = Timer(timeInterval: 300, repeats: true) { _ in
            MainActor.assumeIsolated { CalendarService.shared.reload() }
        }
        t.tolerance = 30
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func request() {
        // 后台 accessory app 需要先激活，否则系统权限弹窗可能不出现
        NSApp.activate(ignoringOtherApps: true)
        store.requestFullAccessToEvents { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.status = EKEventStore.authorizationStatus(for: .event)
                self.reload()
            }
        }
    }

    func reload() {
        if ProcessInfo.processInfo.environment["ISLAND_AGENDA_DEMO"] == "1" {
            let cal = Calendar.current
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
        status = EKEventStore.authorizationStatus(for: .event)
        guard authorized else {
            if !items.isEmpty { items = [] }
            return
        }
        let now = Date()
        let cal = Calendar.current
        let dayStart = selectedDate
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return }
        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
        let showingToday = isToday
        let upcoming = store.events(matching: predicate)
            // 只看今天时隐藏已经结束的会议；看别的日子时整天都列出来
            .filter { !showingToday || $0.endDate > now.addingTimeInterval(-60) }
            .sorted { $0.startDate < $1.startDate }
            .prefix(5)
            .map {
                AgendaItem(
                    id: $0.eventIdentifier ?? UUID().uuidString,
                    title: ($0.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    start: $0.startDate,
                    end: $0.endDate,
                    allDay: $0.isAllDay
                )
            }
            .filter { !$0.title.isEmpty }
        items = upcoming
        if ForceAgenda.on {
            FileHandle.standardError.write(Data("calendar items=\(items.count) status=\(status.rawValue)\n".utf8))
        }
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
