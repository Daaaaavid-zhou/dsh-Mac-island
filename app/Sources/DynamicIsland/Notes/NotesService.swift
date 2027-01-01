import Combine
import Foundation

enum NotesFilter {
    case all
    case pending
    case completed

    var next: NotesFilter {
        switch self {
        case .all: return .pending
        case .pending: return .completed
        case .completed: return .all
        }
    }

    var label: String {
        switch self {
        case .all: return "全部"
        case .pending: return "未完成"
        case .completed: return "已完成"
        }
    }
}

/// 备忘录板块的界面状态。所有 Apple Notes 原文只保存在内存，不写日志。
@MainActor
final class NotesService: ObservableObject {
    static let shared = NotesService()
    static let remindersFolderID = "island.virtual.reminders"
    static let remindersFolderTitle = "提醒"

    @Published private(set) var status: NotesStatus = .idle
    @Published private(set) var accountName = ""
    @Published private(set) var notes: [IslandNote] = []
    @Published private(set) var reminderItems: [IslandNoteItem] = []
    @Published var selectedNoteID: String?
    @Published var filter: NotesFilter = .all
    @Published private(set) var editingTitle = false
    @Published private(set) var isCreating = false
    @Published private(set) var editingItems = false
    @Published private(set) var editingNoteTitle = false
    @Published private(set) var editingItemID: UUID?
    @Published private(set) var deleteConfirmationNoteID: String?
    @Published private(set) var isBusy = false
    @Published private(set) var isSortingItems = false
    @Published private(set) var errorMessage: String?
    /// 刚勾选但还在等划线动画走完的事项。它们暂时留在原位，随后再让位沉底。
    @Published private(set) var settlingItemIDs: Set<UUID> = []
    /// 划线落定前锁住的展示顺序，避免取消完成时从底部瞬移到顶部。
    @Published private(set) var settlingOrder: [UUID]?
    /// 文件夹（专用文件夹内的备忘录与虚拟提醒文件夹）的本地显示顺序。
    @Published private(set) var folderOrder: [String]

    private var isRefreshing = false
    /// Bumped by local mutations so an in-flight polling snapshot cannot overwrite newer state.
    private var dataGeneration: UInt64 = 0
    private var pollingTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var syncPolicy = AdaptivePollingPolicy(initialDelay: 0.8, maximumDelay: 4)
    private let reminders = NotesRemindersCoordinator()
    private static let folderOrderDefaultsKey = "island.notes.folderOrder"

    private init() {
        folderOrder = UserDefaults.standard.stringArray(forKey: Self.folderOrderDefaultsKey) ?? []
        reminders.onChange = { [weak self] items in
            self?.applyReminderItems(items)
        }
    }

    /// 正在输入或确认删除：面板需要临时成为 key window，暂停悬停收起、轮询与媒体快捷键。
    var isEditingText: Bool {
        editingTitle || editingItems || editingNoteTitle || editingItemID != nil || deleteConfirmationNoteID != nil
    }

    var selectedNote: IslandNote? {
        guard let id = selectedNoteID else { return nil }
        if id == Self.remindersFolderID { return remindersFolder }
        guard var note = notes.first(where: { $0.id == id }) else { return nil }
        note.items = displayedOrder(note.items)
        return note
    }

    var isRemindersSelection: Bool {
        selectedNoteID == Self.remindersFolderID
    }

    var hasRemindersFolder: Bool {
        reminderItems.contains(where: { !$0.isStruck })
    }

    /// 系统“提醒事项”的只读镜像；还有未完成条目时才作为虚拟文件夹出现。
    var remindersFolder: IslandNote? {
        guard hasRemindersFolder else { return nil }
        return IslandNote(
            id: Self.remindersFolderID,
            title: Self.remindersFolderTitle,
            items: displayedOrder(reminderItems),
            createdAt: .distantPast,
            modifiedAt: .distantPast
        )
    }

    var deleteConfirmationNote: IslandNote? {
        guard let id = deleteConfirmationNoteID else { return nil }
        return notes.first(where: { $0.id == id })
    }

    /// 岛内展示顺序：未划线在上，已完成划线一律沉底；两边各自保持相对顺序。
    func displayedOrder(_ items: [IslandNoteItem]) -> [IslandNoteItem] {
        if let settlingOrder, !settlingItemIDs.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            let held = settlingOrder.compactMap { byID[$0] }
            let heldIDs = Set(held.map(\.id))
            let remaining = items.filter { !heldIDs.contains($0.id) && !settlingItemIDs.contains($0.id) }
            return held + remaining.filter { !$0.isStruck } + remaining.filter(\.isStruck)
        }
        return items.filter { !$0.isStruck } + items.filter(\.isStruck)
    }

    var filteredNotes: [IslandNote] {
        let real: [IslandNote]
        switch filter {
        case .all:
            real = notes
        case .pending:
            real = notes.filter { note in note.items.contains(where: { !$0.isStruck }) }
        case .completed:
            real = notes.filter { note in !note.items.isEmpty && note.items.allSatisfy(\.isStruck) }
        }
        var visible = real
        // 提醒文件夹不再置顶；默认排在其他文件夹之后，也可拖动到任意位置。
        if let folder = remindersFolder { visible.append(folder) }
        let rank = Dictionary(uniqueKeysWithValues: folderOrder.enumerated().map { ($0.element, $0.offset) })
        return visible.enumerated().sorted { lhs, rhs in
            let left = rank[lhs.element.id] ?? Int.max
            let right = rank[rhs.element.id] ?? Int.max
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    /// 详情时只量当前虚拟或真实笔记；列表时量置顶提醒 + 过滤后的备忘录。
    var notesForLayout: [IslandNote] {
        if let selectedNote { return [selectedNote] }
        return filteredNotes
    }

    func cycleFilter() {
        filter = filter.next
    }

    private func applyReminderItems(_ items: [IslandNoteItem]) {
        reminderItems = items
        if selectedNoteID == Self.remindersFolderID, items.isEmpty {
            selectedNoteID = nil
            editingItems = false
            editingNoteTitle = false
            editingItemID = nil
            endEditingFocusIfNeeded()
        }
    }

    // MARK: - Loading and realtime sync

    /// 由导航点击调用：先按需加载，板块可见时开启约 0.8 秒一次的后台同步。
    func refreshIfNeeded() {
        reminders.start()
        guard !isBusy, !isRefreshing, status == .idle || status == .ready else { return }
        syncPolicy.reset()
        refresh()
    }

    /// 展开且停在备忘录板块时调用。只同步数据和外部编辑，不把岛内临时划线写回 app。
    func activate() {
        refreshIfNeeded()
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.syncPolicy.nextDelay else { return }
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                guard self.status == .ready, !self.isBusy, !self.isSortingItems, !self.isRefreshing,
                      !self.isEditingText, self.deleteConfirmationNoteID == nil else { continue }
                self.refresh()
            }
        }
    }

    func deactivate() {
        pollingTask?.cancel()
        pollingTask = nil
        // 隐藏后不再需要后台整表读取；取消在途脚本，避免它稍后回来更新不可见的界面。
        refreshTask?.cancel()
        refreshTask = nil
        syncPolicy.reset()
    }

    /// 用户点“重试”时允许再次尝试授权。
    func retry() {
        guard !isBusy, !isRefreshing else { return }
        status = .idle
        errorMessage = nil
        reminders.reload()
        refresh()
    }

    func refresh() {
        guard !isBusy, !isRefreshing, status != .requesting else { return }
        isRefreshing = true
        let generation = dataGeneration
        if status != .ready || notes.isEmpty { status = .requesting }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            let result = await NotesBridge.snapshot()
            self.isRefreshing = false
            guard !Task.isCancelled else { return }
            self.refreshTask = nil
            guard generation == self.dataGeneration, !self.isBusy, !self.isSortingItems else { return }
            switch result {
            case .success(let snapshot):
                let previousAccount = self.accountName
                let previousNotes = self.notes
                let changed = previousAccount != snapshot.accountName
                    || previousNotes.count != snapshot.notes.count
                    || !zip(previousNotes, snapshot.notes).allSatisfy { $0.hasSameContent(as: $1) }
                self.apply(snapshot)
                self.syncPolicy.record(changed: changed)
            case .failure(let error):
                if case .cancelled = error { return }
                self.syncPolicy.record(changed: false)
                self.failInitialOrRefresh(error)
            }
        }
    }

    private func apply(_ snapshot: NotesSnapshot, selecting noteID: String? = nil) {
        let previousSelected = selectedNoteID
        let decoded = snapshot.notes
        accountName = snapshot.accountName
        notes = decoded
        status = .ready
        errorMessage = nil
        let wanted = noteID ?? previousSelected
        let wantedExists = decoded.contains(where: { $0.id == wanted })
            || (wanted == Self.remindersFolderID && !reminderItems.isEmpty)
        if wanted != nil, !wantedExists {
            selectedNoteID = nil
            editingItems = false
            editingNoteTitle = false
            editingItemID = nil
            deleteConfirmationNoteID = nil
        } else if let noteID {
            selectedNoteID = noteID
        }
        if let id = deleteConfirmationNoteID, !decoded.contains(where: { $0.id == id }) {
            deleteConfirmationNoteID = nil
        }
        if let editingID = editingItemID {
            let stillExists = selectedNote?.items.contains(where: { $0.id == editingID }) ?? false
            if !stillExists { editingItemID = nil }
        }
        endEditingFocusIfNeeded()
    }

    private func failInitialOrRefresh(_ error: NotesBridgeError) {
        if case .automationDenied = error {
            status = .denied
            errorMessage = nil
            clearEditingState()
        } else {
            let message = error.message
            if status == .ready {
                errorMessage = message
            } else {
                status = .failed(message)
                errorMessage = nil
            }
        }
        endEditingFocusIfNeeded()
    }

    private func failOperation(_ error: NotesBridgeError, prefix: String) {
        if case .automationDenied = error {
            status = .denied
            errorMessage = nil
            clearEditingState()
        } else {
            errorMessage = "\(prefix)：\(error.message)"
        }
        endEditingFocusIfNeeded()
    }

    private func clearEditingState() {
        editingTitle = false
        isCreating = false
        editingItems = false
        editingNoteTitle = false
        editingItemID = nil
        deleteConfirmationNoteID = nil
    }

    // MARK: - Navigation

    func toggle(noteID: String) {
        if selectedNoteID == noteID {
            selectedNoteID = nil
            editingItems = false
        } else {
            selectedNoteID = noteID
            editingItems = false
        }
        editingTitle = false
        isCreating = false
        editingNoteTitle = false
        editingItemID = nil
        deleteConfirmationNoteID = nil
        errorMessage = nil
        endEditingFocusIfNeeded()
    }

    func showList() {
        selectedNoteID = nil
        editingItems = false
        editingTitle = false
        isCreating = false
        editingNoteTitle = false
        editingItemID = nil
        deleteConfirmationNoteID = nil
        errorMessage = nil
        endEditingFocusIfNeeded()
    }

    /// 切到别的岛内板块时结束文字输入；保留当前打开的笔记，回来还能接着看。
    func endTextEditingForNavigation() {
        guard isEditingText || isCreating else { return }
        editingTitle = false
        editingItems = false
        isCreating = false
        editingNoteTitle = false
        editingItemID = nil
        deleteConfirmationNoteID = nil
        errorMessage = nil
        endEditingFocusIfNeeded()
    }

    func clearError() {
        errorMessage = nil
    }

    // MARK: - Titles

    func beginCreatingTitle() {
        guard status == .ready, !isBusy else { return }
        selectedNoteID = nil
        editingItems = false
        editingNoteTitle = false
        editingItemID = nil
        deleteConfirmationNoteID = nil
        isCreating = true
        editingTitle = true
        errorMessage = nil
        IslandWindowController.shared?.focusComposer()
    }

    func cancelTitleEditing() {
        editingTitle = false
        isCreating = false
        errorMessage = nil
        endEditingFocusIfNeeded()
    }

    /// 创建只含标题的新备忘录；输入框由视图在成功后清空。
    func createNote(title rawTitle: String) async -> Bool {
        guard !isBusy, status == .ready else { return false }
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            errorMessage = "标题不能为空"
            return false
        }
        isBusy = true
        dataGeneration &+= 1
        syncPolicy.reset()
        errorMessage = nil
        defer { isBusy = false }
        let html = NotesHTMLCodec.document(title: title, items: [])
        let created = await NotesBridge.create(html: html, title: title, items: [])
        switch created {
        case .failure(let error):
            failOperation(error, prefix: "新建失败")
            return false
        case .success(let id):
            let refreshed = await NotesBridge.snapshot()
            switch refreshed {
            case .success(let snapshot):
                editingTitle = false
                isCreating = false
                apply(snapshot, selecting: id)
                folderOrder.removeAll { $0 == id }
                folderOrder.insert(id, at: 0)
                saveFolderOrder()
                return true
            case .failure(let error):
                failOperation(error, prefix: "刷新失败")
                return false
            }
        }
    }

    /// 双击详情标题进入内联编辑；草稿由视图填入。
    func beginEditingNoteTitle() {
        guard selectedNote != nil, status == .ready, !isRemindersSelection, !isBusy,
              !editingNoteTitle, editingItemID == nil else { return }
        editingNoteTitle = true
        editingItems = false
        deleteConfirmationNoteID = nil
        errorMessage = nil
        IslandWindowController.shared?.focusComposer()
    }

    func cancelEditingNoteTitle() {
        editingNoteTitle = false
        errorMessage = nil
        endEditingFocusIfNeeded()
    }

    @discardableResult
    func commitNoteTitle(_ rawTitle: String) async -> Bool {
        guard !isBusy, !isRemindersSelection, editingNoteTitle, let id = selectedNoteID,
              let index = notes.firstIndex(where: { $0.id == id }) else { return false }
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            errorMessage = "标题不能为空"
            return false
        }
        var updated = notes[index]
        guard updated.title != title else {
            editingNoteTitle = false
            errorMessage = nil
            endEditingFocusIfNeeded()
            return true
        }
        updated.title = title
        updated.modifiedAt = Date()
        guard await persist(updated, at: index, prefix: "更新失败") else { return false }
        editingNoteTitle = false
        errorMessage = nil
        endEditingFocusIfNeeded()
        return true
    }

    // MARK: - Items

    func beginAddingItems() {
        guard selectedNoteID != nil, !isBusy, !editingNoteTitle, editingItemID == nil else { return }
        editingItems = true
        deleteConfirmationNoteID = nil
        errorMessage = nil
        IslandWindowController.shared?.focusComposer()
    }

    func cancelAddingItems() {
        editingItems = false
        errorMessage = nil
        endEditingFocusIfNeeded()
    }

    func appendItem(_ rawText: String) async -> Bool {
        guard !isBusy, let id = selectedNoteID else { return false }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            errorMessage = "事项不能为空"
            return false
        }
        if id == Self.remindersFolderID {
            errorMessage = nil
            do {
                _ = try reminders.create(title: text)
                editingItems = true
                return true
            } catch {
                errorMessage = "添加提醒失败：\(error.localizedDescription)"
                return false
            }
        }
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return false }
        var updated = notes[index]
        let newItem = IslandNoteItem(text: text)
        updated.items.append(newItem)
        updated.modifiedAt = Date()
        guard await persist(updated, at: index, prefix: "添加失败") else { return false }
        editingItems = true
        return true
    }

    /// 先短暂保持原位置，再显示划线；写入 Apple 备忘录的原生核对清单后，事项才平滑沉底。
    func toggleStrike(itemID: UUID) async {
        if isRemindersSelection {
            guard !isBusy,
                  let itemIndex = reminderItems.firstIndex(where: { $0.id == itemID }),
                  let identifier = reminderItems[itemIndex].reminderIdentifier else { return }
            let previous = reminderItems[itemIndex]
            let next = !previous.isStruck
            isBusy = true
            dataGeneration &+= 1
            syncPolicy.reset()
            errorMessage = nil
            defer { isBusy = false }
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard let currentIndex = reminderItems.firstIndex(where: { $0.id == itemID }) else { return }
            settlingOrder = displayedOrder(reminderItems).map(\.id)
            settlingItemIDs.insert(itemID)
            reminderItems[currentIndex].isStruck = next
            scheduleSettlingRelease(for: itemID)
            do {
                try reminders.setCompleted(identifier: identifier, completed: next)
            } catch {
                if let current = reminderItems.firstIndex(where: { $0.id == itemID }) {
                    reminderItems[current] = previous
                }
                settlingItemIDs.remove(itemID)
                if settlingItemIDs.isEmpty { settlingOrder = nil }
                errorMessage = "同步提醒失败：\(error.localizedDescription)"
            }
            return
        }
        guard !isBusy, let id = selectedNoteID,
              let index = notes.firstIndex(where: { $0.id == id }),
              let itemIndex = notes[index].items.firstIndex(where: { $0.id == itemID }) else { return }
        let previous = notes[index]
        let next = !previous.items[itemIndex].isStruck
        isBusy = true
        dataGeneration &+= 1
        syncPolicy.reset()
        errorMessage = nil
        defer { isBusy = false }
        // 1. 短暂停顿，让用户先看到点击落点。
        try? await Task.sleep(nanoseconds: 220_000_000)
        guard selectedNoteID == id,
              let currentIndex = notes.firstIndex(where: { $0.id == id }),
              let currentItemIndex = notes[currentIndex].items.firstIndex(where: { $0.id == itemID }) else { return }
        var updated = notes[currentIndex]
        // 2. 划线先出现，但通过 settlingItemIDs 留在原位。
        settlingOrder = displayedOrder(notes[currentIndex].items).map(\.id)
        settlingItemIDs.insert(itemID)
        updated.items[currentItemIndex].isStruck = next
        updated.modifiedAt = Date()
        notes[currentIndex] = updated
        // 3. 划线展示一小段时间后释放位置，由列表动画把事项送到未完成/已完成分区。
        scheduleSettlingRelease(for: itemID)
        guard await persist(updated, at: currentIndex, prefix: "更新失败", busyAlready: true) else {
            if let rollbackIndex = notes.firstIndex(where: { $0.id == id }) {
                notes[rollbackIndex] = previous
            }
            return
        }
    }

    private func scheduleSettlingRelease(for itemID: UUID) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            self?.settlingItemIDs.remove(itemID)
            if self?.settlingItemIDs.isEmpty == true { self?.settlingOrder = nil }
        }
    }

    func beginEditingItem(itemID: UUID) {
        guard status == .ready, !isBusy, !editingNoteTitle, !editingItems, editingItemID == nil,
              selectedNote?.items.contains(where: { $0.id == itemID }) == true else { return }
        editingItemID = itemID
        deleteConfirmationNoteID = nil
        errorMessage = nil
        IslandWindowController.shared?.focusComposer()
    }

    func cancelEditingItem() {
        editingItemID = nil
        errorMessage = nil
        endEditingFocusIfNeeded()
    }

    func beginSortingItems() {
        guard !isRemindersSelection, selectedNoteID != nil, !isBusy, editingItemID == nil else { return }
        isSortingItems = true
        dataGeneration &+= 1
        syncPolicy.reset()
        deleteConfirmationNoteID = nil
        errorMessage = nil
    }

    func cancelSortingItems() {
        guard isSortingItems else { return }
        isSortingItems = false
        endEditingFocusIfNeeded()
    }

    /// 松手时一次性提交拖动期间实时排好的最终顺序；写回成功前保持本地面板顺序。
    @discardableResult
    func commitItemOrder(_ orderedIDs: [UUID]) async -> Bool {
        defer {
            isSortingItems = false
            endEditingFocusIfNeeded()
        }
        guard !isRemindersSelection, let id = selectedNoteID,
              let index = notes.firstIndex(where: { $0.id == id }),
              !isBusy else { return false }
        let byID = Dictionary(uniqueKeysWithValues: notes[index].items.map { ($0.id, $0) })
        let requested = orderedIDs.compactMap { byID[$0] }
        guard requested.count == notes[index].items.count else { return false }
        let order = displayedOrder(requested)
        let previous = notes[index]
        guard order.map(\.id) != displayedOrder(previous.items).map(\.id) else { return true }
        var updated = previous
        updated.items = order
        updated.modifiedAt = Date()
        notes[index] = updated
        errorMessage = nil
        guard await persist(updated, at: index, prefix: "排序失败") else {
            if let current = notes.firstIndex(where: { $0.id == id }) {
                notes[current] = previous
            }
            return false
        }
        return true
    }

    @discardableResult
    func commitItemEdit(itemID: UUID, text rawText: String) async -> Bool {
        guard !isBusy, editingItemID == itemID, let id = selectedNoteID else { return false }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            errorMessage = "事项不能为空"
            return false
        }
        if id == Self.remindersFolderID {
            guard let itemIndex = reminderItems.firstIndex(where: { $0.id == itemID }),
                  let identifier = reminderItems[itemIndex].reminderIdentifier else { return false }
            guard reminderItems[itemIndex].text != text else {
                editingItemID = nil
                errorMessage = nil
                endEditingFocusIfNeeded()
                return true
            }
            errorMessage = nil
            do {
                try reminders.updateTitle(identifier: identifier, title: text)
                reminderItems[itemIndex].text = text
                editingItemID = nil
                endEditingFocusIfNeeded()
                return true
            } catch {
                errorMessage = "同步提醒失败：\(error.localizedDescription)"
                return false
            }
        }
        guard let index = notes.firstIndex(where: { $0.id == id }),
              let itemIndex = notes[index].items.firstIndex(where: { $0.id == itemID }) else { return false }
        var updated = notes[index]
        guard updated.items[itemIndex].text != text else {
            editingItemID = nil
            errorMessage = nil
            endEditingFocusIfNeeded()
            return true
        }
        updated.items[itemIndex].text = text
        updated.modifiedAt = Date()
        guard await persist(updated, at: index, prefix: "更新失败") else { return false }
        editingItemID = nil
        errorMessage = nil
        endEditingFocusIfNeeded()
        return true
    }

    func deleteItem(itemID: UUID) async {
        guard !isBusy, let id = selectedNoteID else { return }
        if id == Self.remindersFolderID {
            guard let itemIndex = reminderItems.firstIndex(where: { $0.id == itemID }),
                  let identifier = reminderItems[itemIndex].reminderIdentifier else { return }
            errorMessage = nil
            do {
                if editingItemID == itemID { editingItemID = nil }
                try reminders.delete(identifier: identifier)
                reminderItems.remove(at: itemIndex)
                if reminderItems.isEmpty {
                    selectedNoteID = nil
                    editingItems = false
                    editingItemID = nil
                    endEditingFocusIfNeeded()
                }
            } catch {
                errorMessage = "删除提醒失败：\(error.localizedDescription)"
            }
            return
        }
        guard
              let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var updated = notes[index]
        guard let itemIndex = updated.items.firstIndex(where: { $0.id == itemID }) else { return }
        updated.items.remove(at: itemIndex)
        updated.modifiedAt = Date()
        if editingItemID == itemID { editingItemID = nil }
        guard await persist(updated, at: index, prefix: "更新失败") else { return }
        settlingItemIDs.remove(itemID)
        if settlingItemIDs.isEmpty { settlingOrder = nil }
    }

    // MARK: - Delete whole note

    func requestDeleteSelectedNote() {
        guard !isBusy, !isRemindersSelection, let id = selectedNoteID, notes.contains(where: { $0.id == id }) else { return }
        editingNoteTitle = false
        editingItemID = nil
        editingItems = false
        deleteConfirmationNoteID = id
        errorMessage = nil
    }

    func cancelDeleteNote() {
        deleteConfirmationNoteID = nil
        errorMessage = nil
        endEditingFocusIfNeeded()
    }

    func confirmDeleteNote() async {
        guard !isBusy, let id = deleteConfirmationNoteID,
              let index = notes.firstIndex(where: { $0.id == id }) else { return }
        isBusy = true
        dataGeneration &+= 1
        syncPolicy.reset()
        errorMessage = nil
        defer { isBusy = false }
        deleteConfirmationNoteID = nil
        let result = await NotesBridge.delete(id: id)
        switch result {
        case .success:
            notes.remove(at: index)
            settlingItemIDs.removeAll()
            settlingOrder = nil
            folderOrder.removeAll { $0 == id }
            saveFolderOrder()
            selectedNoteID = nil
            editingTitle = false
            isCreating = false
            editingItems = false
            editingNoteTitle = false
            editingItemID = nil
            errorMessage = nil
            endEditingFocusIfNeeded()
        case .failure(let error):
            failOperation(error, prefix: "删除失败")
        }
    }

    // MARK: - Persistence

    private func persistedHTML(for note: IslandNote) -> String {
        NotesHTMLCodec.document(title: note.title, items: note.items)
    }

    private func persist(_ updated: IslandNote, at index: Int, prefix: String, busyAlready: Bool = false) async -> Bool {
        guard busyAlready || !isBusy else { return false }
        let id = updated.id
        dataGeneration &+= 1
        syncPolicy.reset()
        if !busyAlready { isBusy = true }
        errorMessage = nil
        defer { if !busyAlready { isBusy = false } }
        let result = await NotesBridge.update(
            id: id,
            html: persistedHTML(for: updated),
            title: updated.title,
            items: updated.items
        )
        switch result {
        case .success:
            guard let currentIndex = notes.firstIndex(where: { $0.id == id }) else { return true }
            notes[currentIndex] = updated
            return true
        case .failure(let error):
            failOperation(error, prefix: prefix)
            return false
        }
    }

    private func endEditingFocusIfNeeded() {
        guard !isEditingText else { return }
        IslandWindowController.shared?.endComposerFocus()
    }

    // MARK: - Folder ordering

    /// 列表松手时保存显示顺序；未显示的过滤项继续保留在末尾。
    func commitFolderOrder(_ orderedIDs: [String]) {
        var next = orderedIDs.filter { !$0.isEmpty }
        let allIDs = (notes.map(\.id) + (hasRemindersFolder ? [Self.remindersFolderID] : []))
        for id in folderOrder where allIDs.contains(id) && !next.contains(id) { next.append(id) }
        for id in allIDs where !next.contains(id) { next.append(id) }
        folderOrder = next
        saveFolderOrder()
    }

    private func saveFolderOrder() {
        UserDefaults.standard.set(folderOrder, forKey: Self.folderOrderDefaultsKey)
    }
}
