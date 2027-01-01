import CryptoKit
import EventKit
import Foundation

enum NotesReminderError: LocalizedError {
    case missing
    case noWritableList

    var errorDescription: String? {
        switch self {
        case .missing: return "这条提醒已经不存在"
        case .noWritableList: return "没有可写入的提醒列表"
        }
    }
}

/// 只读 EventKit 提醒生成岛内置顶的虚拟文件夹；写回的是系统“提醒事项”，不碰 Apple 备忘录。
@MainActor
final class NotesRemindersCoordinator {
    var onChange: (([IslandNoteItem]) -> Void)?

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?
    private var requestInFlight = false
    private var generation = 0

    func start() {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged,
                object: store,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.reload() }
            }
        }
        reload()
    }

    func reload() {
        generation &+= 1
        let token = generation
        let status = EKEventStore.authorizationStatus(for: .reminder)
        switch status {
        case .fullAccess, .authorized:
            let predicate = store.predicateForReminders(in: nil)
            store.fetchReminders(matching: predicate) { [weak self] reminders in
                let values = reminders ?? []
                Task { @MainActor in
                    guard let self, token == self.generation else { return }
                    self.publish(values)
                }
            }
        case .notDetermined:
            guard !requestInFlight else { return }
            requestInFlight = true
            store.requestFullAccessToReminders { [weak self] _, _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.requestInFlight = false
                    self.reload()
                }
            }
        default:
            onChange?([])
        }
    }

    private func publish(_ reminders: [EKReminder]) {
        var pending: [(item: IslandNoteItem, due: Date, tie: String)] = []
        var completed: [(item: IslandNoteItem, when: Date, tie: String)] = []
        for reminder in reminders {
            let title = (reminder.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let identifier = reminder.calendarItemIdentifier
            let item = IslandNoteItem(
                id: Self.stableID(identifier: identifier),
                text: title,
                isStruck: reminder.isCompleted,
                reminderIdentifier: identifier
            )
            if reminder.isCompleted {
                completed.append((item, reminder.completionDate ?? .distantPast, identifier))
            } else {
                pending.append((item, Self.dueDate(of: reminder) ?? .distantFuture, identifier))
            }
        }
        pending.sort {
            if $0.due != $1.due { return $0.due < $1.due }
            let ordered = $0.item.text.localizedStandardCompare($1.item.text)
            return ordered == .orderedSame ? $0.tie < $1.tie : ordered == .orderedAscending
        }
        completed.sort {
            if $0.when != $1.when { return $0.when > $1.when }
            return $0.tie < $1.tie
        }
        onChange?(pending.map(\.item) + completed.map(\.item))
    }

    private static func dueDate(of reminder: EKReminder) -> Date? {
        guard let components = reminder.dueDateComponents,
              components.year != nil || components.month != nil || components.day != nil
        else { return nil }
        return Calendar.current.date(from: components)
    }

    private static func stableID(identifier: String) -> UUID {
        let digest = SHA256.hash(data: Data("reminder|\(identifier)".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    // MARK: - Writes (system Reminders only)

    private func reminder(for identifier: String) throws -> EKReminder {
        guard let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else {
            throw NotesReminderError.missing
        }
        return reminder
    }

    func setCompleted(identifier: String, completed: Bool) throws {
        let reminder = try reminder(for: identifier)
        reminder.isCompleted = completed
        reminder.completionDate = completed ? Date() : nil
        try store.save(reminder, commit: true)
        reload()
    }

    func updateTitle(identifier: String, title: String) throws {
        let reminder = try reminder(for: identifier)
        reminder.title = title
        try store.save(reminder, commit: true)
        reload()
    }

    func delete(identifier: String) throws {
        let reminder = try reminder(for: identifier)
        try store.remove(reminder, commit: true)
        reload()
    }

    @discardableResult
    func create(title: String) throws -> String {
        guard let calendar = store.defaultCalendarForNewReminders()
            ?? store.calendars(for: .reminder).first(where: { $0.allowsContentModifications })
        else {
            throw NotesReminderError.noWritableList
        }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = calendar
        try store.save(reminder, commit: true)
        reload()
        return reminder.calendarItemIdentifier
    }
}
