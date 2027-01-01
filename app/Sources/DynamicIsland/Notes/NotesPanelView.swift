import AppKit
import SwiftUI

/// 输入框草稿独立于服务状态，打字不会触发布局高度重算。
@MainActor
final class NotesComposerDrafts: ObservableObject {
    static let shared = NotesComposerDrafts()
    @Published var title = ""
    @Published var item = ""
    @Published var inlineTitle = ""
    @Published var inlineItem = ""
}

/// 岛内事项拖拽状态。frames 只在布局更新时写入，不参与 SwiftUI 重绘。
/// 拖动经过其他事项时就地更新预览顺序，其余行随列表布局弹性让位；
/// 被拖行按“指针位移 − 槽位变化”抵消布局移动，始终贴在指针下，松手后才写回 Apple 备忘录。
@MainActor
final class NotesDragState: ObservableObject {
    static let shared = NotesDragState()
    @Published private(set) var draggingID: UUID?
    @Published private(set) var targetID: UUID?
    @Published private(set) var previewOrder: [UUID] = []
    @Published private(set) var translation: CGSize = .zero
    private var frames: [UUID: CGRect] = [:]
    private var initialOrder: [UUID] = []
    private var struck: [UUID: Bool] = [:]
    private var layoutShift: CGFloat = 0
    private var currentSlotY: CGFloat = 0

    var visualTranslation: CGFloat { translation.height - layoutShift }

    func setFrames(_ newFrames: [UUID: CGRect]) {
        frames = newFrames
    }

    func begin(_ id: UUID, items: [IslandNoteItem]) {
        guard draggingID == nil, previewOrder.isEmpty else { return }
        let order = items.map(\.id)
        guard order.contains(id) else { return }
        draggingID = id
        targetID = nil
        translation = .zero
        initialOrder = order
        previewOrder = order
        struck = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.isStruck) })
        layoutShift = 0
        currentSlotY = frames[id]?.minY ?? 0
    }

    func update(location: CGPoint, translation: CGSize) {
        guard let draggingID else { return }
        self.translation = translation
        let hit = frames.first { id, frame in
            id != draggingID && frame.contains(location)
        }?.key
        guard let hit, struck[hit] == struck[draggingID] else {
            if targetID != nil { targetID = nil }
            return
        }
        if targetID != hit { targetID = hit }
        moveInPreview(draggingID, over: hit)
    }

    /// 仅重新排列预览数组，不触发 Apple Notes 写入；同组（未完成 / 已完成）才交换。
    private func moveInPreview(_ id: UUID, over target: UUID) {
        guard let from = previewOrder.firstIndex(of: id),
              let destination = previewOrder.firstIndex(of: target),
              from != destination else { return }
        let newSlotY = frames[target]?.minY ?? currentSlotY
        let moved = previewOrder.remove(at: from)
        var order = previewOrder
        order.insert(moved, at: destination)
        previewOrder = order
        layoutShift += newSlotY - currentSlotY
        currentSlotY = newSlotY
    }

    /// 返回最终顺序；有变化时保留预览，直到 NotesService 写回（或失败回滚）后清掉。
    func finish() -> (item: UUID, orderedIDs: [UUID])? {
        guard let draggingID else { return nil }
        let finalOrder = previewOrder
        let changed = finalOrder != initialOrder
        self.draggingID = nil
        targetID = nil
        translation = .zero
        layoutShift = 0
        currentSlotY = 0
        struck = [:]
        if !changed {
            initialOrder = []
            previewOrder = []
        }
        return (draggingID, finalOrder)
    }

    func clearPreview() {
        if !previewOrder.isEmpty { previewOrder = [] }
        if !initialOrder.isEmpty { initialOrder = [] }
    }

    func reset() {
        if draggingID != nil { draggingID = nil }
        if targetID != nil { targetID = nil }
        if translation != .zero { translation = .zero }
        struck = [:]
        layoutShift = 0
        currentSlotY = 0
        clearPreview()
    }
}

/// 文件夹列表的拖动排序：与事项使用同一套弹性让位模型。
@MainActor
final class NotesFolderDragState: ObservableObject {
    static let shared = NotesFolderDragState()
    @Published private(set) var draggingID: String?
    @Published private(set) var previewOrder: [String] = []
    @Published private(set) var translation: CGSize = .zero
    private var frames: [String: CGRect] = [:]
    private var initialOrder: [String] = []
    private var layoutShift: CGFloat = 0
    private var currentSlotY: CGFloat = 0

    var visualTranslation: CGFloat { translation.height - layoutShift }

    func setFrames(_ newFrames: [String: CGRect]) { frames = newFrames }

    func begin(_ id: String, orderedIDs: [String]) {
        guard draggingID == nil, previewOrder.isEmpty, orderedIDs.contains(id) else { return }
        draggingID = id
        initialOrder = orderedIDs
        previewOrder = orderedIDs
        translation = .zero
        layoutShift = 0
        currentSlotY = frames[id]?.minY ?? 0
    }

    func update(location: CGPoint, translation: CGSize) {
        guard let draggingID else { return }
        self.translation = translation
        guard let target = frames.first(where: { id, frame in id != draggingID && frame.contains(location) })?.key,
              let from = previewOrder.firstIndex(of: draggingID),
              let destination = previewOrder.firstIndex(of: target), from != destination else { return }
        let targetY = frames[target]?.minY ?? currentSlotY
        let moved = previewOrder.remove(at: from)
        previewOrder.insert(moved, at: destination)
        layoutShift += targetY - currentSlotY
        currentSlotY = targetY
    }

    func finish() -> (id: String, orderedIDs: [String], changed: Bool)? {
        guard let draggingID else { return nil }
        let result = (draggingID, previewOrder, previewOrder != initialOrder)
        self.draggingID = nil
        translation = .zero
        layoutShift = 0
        currentSlotY = 0
        initialOrder = []
        if !result.2 { previewOrder = [] }
        return result
    }

    func clearPreview() {
        if !previewOrder.isEmpty { previewOrder = [] }
        initialOrder = []
    }

    func reset() {
        draggingID = nil
        translation = .zero
        layoutShift = 0
        currentSlotY = 0
        initialOrder = []
        clearPreview()
    }
}

struct NotesFolderFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct NotesItemFrameKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// 删除确认的入场/退场状态。蒙层、文字和框体分别按各自的节奏淡入、轻弹，避免整块一起生硬出现。
@MainActor
final class NotesDeleteDialogMotion: ObservableObject {
    static let shared = NotesDeleteDialogMotion()

    @Published private(set) var isRevealed = false
    @Published private(set) var isDismissing = false
    private var revealTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?

    func reveal() {
        revealTask?.cancel()
        dismissTask?.cancel()
        dismissTask = nil
        isDismissing = false
        isRevealed = false
        revealTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            self.isRevealed = true
        }
    }

    func dismiss(completion: @escaping @MainActor () -> Void) {
        guard !isDismissing else { return }
        isDismissing = true
        isRevealed = false
        revealTask?.cancel()
        dismissTask?.cancel()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        dismissTask = Task { @MainActor [weak self] in
            if !reduceMotion {
                try? await Task.sleep(nanoseconds: 310_000_000)
            }
            guard !Task.isCancelled else { return }
            self?.isDismissing = false
            completion()
        }
    }

    func reset() {
        revealTask?.cancel()
        dismissTask?.cancel()
        revealTask = nil
        dismissTask = nil
        isDismissing = false
        isRevealed = false
    }
}

private struct NotesDialogButtonStyle: ButtonStyle {
    let pressedFill: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34)
            .background(configuration.isPressed ? pressedFill : Color.clear)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// 岛内官方备忘录板块。一级为标题列表；展开后标题可双击编辑，事项可双击改字、
/// 勾选仅在岛内沉底、六点拖柄排序，完成后的写回使用原始 app 划线状态。
struct NotesPanelView: View {
    @ObservedObject var service: NotesService
    @ObservedObject private var drafts: NotesComposerDrafts
    @ObservedObject private var drag: NotesDragState
    @ObservedObject private var folderDrag: NotesFolderDragState
    @ObservedObject private var scrollbar: NotesScrollbarModel
    @ObservedObject private var deleteDialog: NotesDeleteDialogMotion
    @ObservedObject private var power: PowerService

    @MainActor
    init() {
        self.service = .shared
        self.drafts = .shared
        self.drag = .shared
        self.folderDrag = .shared
        self.scrollbar = .shared
        self.deleteDialog = .shared
        self.power = .shared
    }

    var body: some View {
        Group {
            if let note = service.selectedNote {
                detail(note)
            } else if service.editingTitle {
                titleComposer
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay {
            if let note = service.deleteConfirmationNote {
                deleteConfirmation(note)
                    // 确认层挂在备忘录内容的 padded 容器里；向外抵掉同一圈留白，
                    // 让半透明蒙层铺满整个岛体，而不是只在中间留下灰色矩形。
                    .padding(.horizontal, -NotesLayout.horizontalPadding)
                    .padding(.top, -NotesLayout.topPadding)
                    .padding(.bottom, -NotesLayout.bottomPadding)
            }
        }
        .onChange(of: service.editingTitle) { _, editing in
            if editing { drafts.title = "" }
            drag.reset()
            folderDrag.reset()
        }
        .onChange(of: service.editingItems) { _, editing in
            if !editing { drafts.item = "" }
        }
        .onChange(of: service.selectedNoteID) { _, _ in
            drag.reset()
            folderDrag.reset()
            service.cancelSortingItems()
        }
        .onChange(of: service.filter) { _, _ in folderDrag.reset() }
        .onChange(of: service.editingItemID) { _, editing in
            if editing == nil { drag.reset() }
        }
        .onDisappear {
            drag.reset()
            folderDrag.reset()
            scrollbar.reset()
            deleteDialog.reset()
            service.cancelSortingItems()
        }
    }

    // MARK: - List

    private var list: some View {
        VStack(spacing: 0) {
            header(showsFilter: true)
            Spacer().frame(height: 7)
            listBody
            if let error = service.errorMessage {
                errorLine(error)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var listBody: some View {
        switch service.status {
        case .idle, .requesting:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white.opacity(0.62))
                    .frame(width: 14, height: 14)
                Text("正在连接备忘录…")
                    .notesFont(size: 13, weight: .medium)
                    .foregroundStyle(.white.opacity(0.66))
                Spacer(minLength: 0)
            }
            .frame(height: 32, alignment: .leading)
        case .denied:
            VStack(alignment: .leading, spacing: 0) {
                Text("需要允许灵动岛访问备忘录")
                    .notesFont(size: 13.5, weight: .medium)
                    .foregroundStyle(.white.opacity(0.94))
                Text("可在 系统设置 → 隐私与安全性 → 自动化 中开启")
                    .notesFont(size: 11, weight: .regular)
                    .foregroundStyle(.white.opacity(0.52))
                    .padding(.top, 3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                HStack(spacing: 8) {
                    instructionButton("打开系统设置") { openAutomationSettings() }
                    instructionButton("重试") { service.retry() }
                }
                .padding(.top, 7)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 0) {
                Text("暂时无法读取备忘录")
                    .notesFont(size: 13.5, weight: .medium)
                    .foregroundStyle(.white.opacity(0.94))
                Text(reason)
                    .notesFont(size: 11, weight: .regular)
                    .foregroundStyle(.white.opacity(0.52))
                    .padding(.top, 3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                instructionButton("重试") { service.retry() }
                    .padding(.top, 7)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .ready:
            if service.filteredNotes.isEmpty {
                if service.notes.isEmpty {
                Text("还没有备忘录，点右上角 ＋ 新建")
                    .notesFont(size: 11.5, weight: .regular)
                    .foregroundStyle(.white.opacity(0.46))
                    .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                } else {
                Text("没有「\(service.filter.label)」的备忘录")
                    .notesFont(size: 12.5, weight: .regular)
                    .foregroundStyle(.white.opacity(0.52))
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(displayedFolders) { note in
                            noteRow(note)
                        }
                    }
                    .padding(.vertical, 0)
                    .padding(.bottom, 1)
                    .coordinateSpace(name: "notesFolders")
                    .onPreferenceChange(NotesFolderFrameKey.self) { folderDrag.setFrames($0) }
                    .animation(.spring(response: 0.3, dampingFraction: 0.83, blendDuration: 0.08), value: folderDrag.previewOrder)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func noteRow(_ note: IslandNote) -> some View {
        let isDragging = folderDrag.draggingID == note.id
        return Button { service.toggle(noteID: note.id) } label: {
            HStack(spacing: 8) {
                Text(note.title)
                    .notesFont(size: 13.5, weight: .semibold)
                    .foregroundStyle(.white.opacity(0.97))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(note.items.count)")
                    .notesFont(size: 10.5, weight: .medium)
                    .foregroundStyle(.white.opacity(0.48))
                    .frame(width: 24, alignment: .trailing)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.27))
                    .frame(width: 7)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { NotesRowDivider() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            if isDragging {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
                    )
                    .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
            }
        }
        .background {
            if !isDragging {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: NotesFolderFrameKey.self,
                        value: [note.id: proxy.frame(in: .named("notesFolders"))]
                    )
                }
            }
        }
        .offset(y: isDragging ? folderDrag.visualTranslation : 0)
        .zIndex(isDragging ? 10 : 0)
        .highPriorityGesture(folderDragGesture(for: note))
        .accessibilityLabel("\(note.title)，\(note.items.count) 个事项")
    }

    private var displayedFolders: [IslandNote] {
        let folders = service.filteredNotes
        guard !folderDrag.previewOrder.isEmpty, folderDrag.previewOrder.count == folders.count else { return folders }
        let byID = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        let arranged = folderDrag.previewOrder.compactMap { byID[$0] }
        return arranged.count == folders.count ? arranged : folders
    }

    private func folderDragGesture(for note: IslandNote) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("notesFolders"))
            .onChanged { value in
                guard !service.isBusy, service.status == .ready, !service.editingTitle else { return }
                if folderDrag.draggingID != note.id {
                    guard folderDrag.draggingID == nil else { return }
                    folderDrag.begin(note.id, orderedIDs: displayedFolders.map(\.id))
                }
                folderDrag.update(location: value.location, translation: value.translation)
            }
            .onEnded { _ in
                guard let finished = folderDrag.finish() else { return }
                if finished.changed { service.commitFolderOrder(finished.orderedIDs) }
                folderDrag.clearPreview()
            }
    }

    // MARK: - List Header

    private func header(showsFilter: Bool) -> some View {
        HStack(spacing: 6) {
            Text("备忘录")
                .notesFont(size: 13.5, weight: .semibold)
                .foregroundStyle(.white.opacity(0.96))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: 160, alignment: .leading)
            Spacer(minLength: 4)
            if showsFilter, service.status == .ready, !service.notes.isEmpty, !service.editingTitle {
                Button { service.cycleFilter() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(service.filter.label)
                            .notesFont(size: 10.5, weight: .medium)
                    }
                    .foregroundStyle(.white.opacity(service.filter == .all ? 0.58 : 0.88))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Capsule().fill(Color.white.opacity(service.filter == .all ? 0.07 : 0.14)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("筛选：\(service.filter.label)")
            }
            if service.status == .ready, !service.editingTitle {
                Button { service.beginCreatingTitle() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建备忘录")
            }
        }
        .frame(height: NotesLayout.headerHeight)
    }

    // MARK: - Create Title

    private var titleComposer: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("备忘录")
                    .notesFont(size: 13.5, weight: .semibold)
                    .foregroundStyle(.white.opacity(0.96))
                Spacer(minLength: 0)
            }
            .frame(height: NotesLayout.headerHeight)
            Spacer().frame(height: 7)
            HStack(spacing: 4) {
                TextField("输入备忘录标题…", text: $drafts.title)
                    .textFieldStyle(.plain)
                    .notesFont(size: 14, weight: .regular)
                    .foregroundStyle(.white)
                    .tint(.white.opacity(0.72))
                    .disabled(service.isBusy)
                    .onSubmit { submitTitle() }
                composerAction(icon: "checkmark", label: "确认新建标题", enabled: !trimmedDraft(drafts.title).isEmpty && !service.isBusy) {
                    submitTitle()
                }
                composerAction(icon: "xmark", label: "取消新建标题", enabled: !service.isBusy) {
                    service.cancelTitleEditing()
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: NotesLayout.titleFieldHeight)
            .background(fieldBackground)
            if let error = service.errorMessage { errorLine(error) }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Detail

    private func detail(_ note: IslandNote) -> some View {
        let visibleItems = displayedItems(for: note)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { service.showList() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.09)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(service.isBusy)
                .accessibilityLabel("返回备忘录列表")
                Text(note.id == NotesService.remindersFolderID ? "提醒事项" : "备忘录")
                    .notesFont(size: 13.5, weight: .semibold)
                    .foregroundStyle(.white.opacity(0.96))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: 180, alignment: .leading)
                Spacer(minLength: 4)
                if !service.editingItems, !service.editingNoteTitle {
                    Button { service.beginAddingItems() } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(service.isBusy)
                    .accessibilityLabel("添加事项")
                }
            }
            .frame(height: NotesLayout.headerHeight)
            Spacer().frame(height: 5)
            titleRow(note)
            if note.items.isEmpty, !service.editingItems {
                Spacer().frame(height: 8)
                Text("还没有事项，点右上角 ＋ 添加")
                    .notesFont(size: 11.5, weight: .regular)
                    .foregroundStyle(.white.opacity(0.46))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !note.items.isEmpty {
                Spacer().frame(height: 7)
                GeometryReader { viewport in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            ForEach(visibleItems) { item in
                                itemRow(item)
                            }
                        }
                        .padding(.bottom, 1)
                        .background {
                            NotesScrollViewResolver(model: scrollbar)
                                .frame(width: 0, height: 0)
                        }
                        .overlay(alignment: .topLeading) {
                            GeometryReader { content in
                                Color.clear.preference(
                                    key: NotesScrollSnapshotKey.self,
                                    value: NotesScrollSnapshot(
                                        contentHeight: content.size.height,
                                        offset: -content.frame(in: .named("notesScrollArea")).minY
                                    )
                                )
                            }
                        }
                        .coordinateSpace(name: "notesItems")
                        .onPreferenceChange(NotesItemFrameKey.self) { frames in
                            drag.setFrames(frames)
                        }
                        .animation(.spring(response: 0.3, dampingFraction: 0.83, blendDuration: 0.08), value: drag.previewOrder)
                        .animation(.spring(response: 0.48, dampingFraction: 0.86, blendDuration: 0.08), value: visibleItems.map(\.id))
                    }
                    .frame(maxWidth: .infinity)
                    .coordinateSpace(name: "notesScrollArea")
                    .onAppear { scrollbar.updateViewport(viewport.size.height) }
                    .onChange(of: viewport.size.height) { _, height in
                        scrollbar.updateViewport(height)
                    }
                    .onPreferenceChange(NotesScrollSnapshotKey.self) { snapshot in
                        scrollbar.updateSnapshot(snapshot)
                    }
                    .overlay(alignment: .trailing) {
                        NotesGlassScrollbar(model: scrollbar)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            Spacer(minLength: 0)
            if service.editingItems {
                Spacer().frame(height: 7)
                itemComposer
            }
            if let error = service.errorMessage { errorLine(error) }
        }
    }

    @ViewBuilder
    private func titleRow(_ note: IslandNote) -> some View {
        if service.editingNoteTitle {
            HStack(alignment: .center, spacing: 6) {
                TextField("备忘录标题…", text: $drafts.inlineTitle)
                    .textFieldStyle(.plain)
                    .notesFont(size: 24, weight: .bold)
                    .foregroundStyle(.white)
                    .tint(.white.opacity(0.72))
                    .lineLimit(1)
                    .disabled(service.isBusy)
                    .onSubmit { submitInlineTitle() }
                composerAction(icon: "checkmark", label: "确认编辑标题", enabled: !trimmedDraft(drafts.inlineTitle).isEmpty && !service.isBusy) {
                    submitInlineTitle()
                }
                composerAction(icon: "xmark", label: "取消编辑标题", enabled: !service.isBusy) {
                    service.cancelEditingNoteTitle()
                }
            }
            .frame(minHeight: 24)
        } else {
            let isReminders = note.id == NotesService.remindersFolderID
            HStack(alignment: .top, spacing: 6) {
                Text(note.title)
                    .notesFont(size: 24, weight: .bold)
                    .foregroundStyle(.white.opacity(0.98))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if !isReminders { beginInlineTitle(note) }
                    }
                    .help(isReminders ? "来自系统提醒事项" : "双击编辑标题")
                if !isReminders {
                    Button { service.requestDeleteSelectedNote() } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.34))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(service.isBusy)
                    .accessibilityLabel("删除整篇备忘录：\(note.title)")
                }
            }
        }
    }

    private func itemRow(_ item: IslandNoteItem) -> some View {
        let isEditing = service.editingItemID == item.id
        let isDragging = drag.draggingID == item.id
        return HStack(spacing: 3) {
            Button {
                guard !service.isBusy, !isEditing else { return }
                Task { await service.toggleStrike(itemID: item.id) }
            } label: {
                Image(systemName: item.isStruck ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.white.opacity(item.isStruck ? 0.78 : 0.56))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(service.isBusy || isEditing)
            .accessibilityLabel("\(item.isStruck ? "取消完成" : "标记完成")：\(item.text)")

            if isEditing {
                TextField("事项内容…", text: $drafts.inlineItem)
                    .textFieldStyle(.plain)
                    .notesFont(size: 14.5, weight: .regular)
                    .foregroundStyle(.white)
                    .tint(.white.opacity(0.72))
                    .lineLimit(1)
                    .disabled(service.isBusy)
                    .onSubmit { submitInlineItem(item) }
                composerAction(icon: "checkmark", label: "确认编辑事项", enabled: !trimmedDraft(drafts.inlineItem).isEmpty && !service.isBusy) {
                    submitInlineItem(item)
                }
                composerAction(icon: "xmark", label: "取消编辑事项", enabled: !service.isBusy) {
                    service.cancelEditingItem()
                }
            } else {
                Text(item.text)
                    .notesFont(size: 14.5, weight: .regular)
                    .foregroundStyle(.white.opacity(item.isStruck ? 0.43 : 0.96))
                    .strikethrough(item.isStruck, color: .white.opacity(0.40))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { beginInlineItem(item) }
                    .help("双击编辑事项")

                Button {
                    guard !service.isBusy else { return }
                    Task { await service.deleteItem(itemID: item.id) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.28))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(service.isBusy)
                .accessibilityLabel("删除事项：\(item.text)")

                if !service.isRemindersSelection {
                    dragHandle(item)
                }
            }
        }
        .padding(.trailing, NotesLayout.scrollbarGutter)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if isDragging {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
                    )
                    .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
            }
        }
        .overlay(alignment: .bottom) { NotesRowDivider() }
        .background {
            if !isDragging {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: NotesItemFrameKey.self,
                        value: [item.id: proxy.frame(in: .named("notesItems"))]
                    )
                }
            }
        }
        .offset(y: isDragging ? drag.visualTranslation : 0)
        .zIndex(isDragging ? 10 : 0)
    }

    private func dragHandle(_ item: IslandNoteItem) -> some View {
        let visible = service.displayedOrder(service.selectedNote?.items ?? [])
        let position = visible.firstIndex(where: { $0.id == item.id }) ?? 0
        return SixDotDragHandle(color: .white.opacity(drag.draggingID == item.id ? 0.76 : 0.34))
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
            .opacity(service.isBusy ? 0.45 : 1)
            .gesture(dragGesture(for: item))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("排序：\(item.text)")
            .accessibilityValue("第 \(position + 1) 项，共 \(visible.count) 项\(item.isStruck ? "，已完成" : "")")
            .accessibilityHint("拖动可调整顺序，也可执行上移或下移")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { moveAccessibly(item, by: -1) }
            .accessibilityAction(named: "上移") { moveAccessibly(item, by: -1) }
            .accessibilityAction(named: "下移") { moveAccessibly(item, by: 1) }
            .help("按住拖动排序")
    }

    /// 不依赖鼠标拖动：VoiceOver 可通过“上移/下移”动作完成同样的持久化排序。
    private func moveAccessibly(_ item: IslandNoteItem, by delta: Int) {
        guard !service.isBusy, service.editingItemID == nil, !service.isRemindersSelection else { return }
        let visible = service.displayedOrder(service.selectedNote?.items ?? [])
        guard let from = visible.firstIndex(where: { $0.id == item.id }) else { return }
        let to = from + delta
        guard visible.indices.contains(to) else { return }
        let candidate = visible[to]
        // 已完成与未完成是两段独立排序；不在无障碍动作里偷偷跨段改变基础顺序。
        guard candidate.isStruck == item.isStruck else { return }
        var ids = visible.map(\.id)
        ids.swapAt(from, to)
        Task { await service.commitItemOrder(ids) }
    }

    private func dragGesture(for item: IslandNoteItem) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("notesItems"))
            .onChanged { value in
                guard !service.isBusy, service.editingItemID == nil else { return }
                if drag.draggingID != item.id {
                    guard drag.draggingID == nil else { return }
                    guard let note = service.selectedNote else { return }
                    drag.begin(item.id, items: note.items)
                    service.beginSortingItems()
                }
                drag.update(location: value.location, translation: value.translation)
            }
            .onEnded { _ in
                guard let finished = drag.finish() else { return }
                let previous = service.selectedNote?.items.map(\.id) ?? []
                guard finished.orderedIDs != previous else {
                    drag.clearPreview()
                    service.cancelSortingItems()
                    return
                }
                Task {
                    await service.commitItemOrder(finished.orderedIDs)
                    drag.clearPreview()
                }
            }
    }

    /// 拖动中按实时预览顺序渲染；松手写回期间继续保留最终顺序，避免列表闪回旧位置。
    private func displayedItems(for note: IslandNote) -> [IslandNoteItem] {
        guard !drag.previewOrder.isEmpty, drag.previewOrder.count == note.items.count else {
            return note.items
        }
        let byID = Dictionary(uniqueKeysWithValues: note.items.map { ($0.id, $0) })
        let arranged = drag.previewOrder.compactMap { byID[$0] }
        return arranged.count == note.items.count ? arranged : note.items
    }

    private var itemComposer: some View {
        HStack(spacing: 4) {
            TextField("添加事项…", text: $drafts.item)
                .textFieldStyle(.plain)
                .notesFont(size: 14, weight: .regular)
                .foregroundStyle(.white)
                .tint(.white.opacity(0.72))
                .disabled(service.isBusy)
                .onSubmit { submitItem() }
            composerAction(icon: "checkmark", label: "确认添加事项", enabled: !trimmedDraft(drafts.item).isEmpty && !service.isBusy) {
                submitItem()
            }
            composerAction(icon: "xmark", label: "收起添加事项", enabled: !service.isBusy) {
                service.cancelAddingItems()
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: NotesLayout.composerHeight)
        .background(fieldBackground)
    }

    // MARK: - Delete confirmation

    /// 确认弹窗的层级与动效改写自 WeUI（MIT，© 2017 THL A29 Limited，
    /// https://github.com/Tencent/weui）的 weui-dialog.less：居中圆角框、标题正文与底部分栏双按钮；
    /// 蒙层淡入，框体从 0.88 倍轻弹到 1。普通模式使用白底深字；
    /// 省电模式切回黑底白字的深色版本，降低屏幕发光，文案与交互保持不变。
    private func deleteConfirmation(_ note: IslandNote) -> some View {
        let isDark = power.isLowPowerMode
        let cardFill = isDark ? Color.black : Color.white
        let titleColor = isDark ? Color.white.opacity(0.98) : Color(red: 0.10, green: 0.10, blue: 0.11)
        let muted = isDark ? Color.white.opacity(0.62) : Color.black.opacity(0.56)
        let deleteRed = isDark
            ? Color(red: 1.0, green: 0.16, blue: 0.18)
            : Color(red: 0.86, green: 0.13, blue: 0.11)
        // 浅色卡片用黑墨细线，深色卡片用灰白细线，都保留 0.5pt 的精细宽度。
        let line = isDark ? Color.white.opacity(0.30) : Color.black.opacity(0.10)
        let pressedFill = isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
        let shadowColor = isDark ? Color.black.opacity(0.42) : Color.black.opacity(0.24)
        let shadowRadius: CGFloat = isDark ? 14 : 20
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let maskEase = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.24)
        let contentEase = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.22)
        let pop = Animation.timingCurve(0.3, 1.28, 0.5, 1, duration: 0.3)
        return ZStack {
            Color.black.opacity(deleteDialog.isRevealed ? 0.5 : 0)
                .contentShape(Rectangle())
                .onTapGesture { cancelDeleteConfirmation() }
                .animation(reduceMotion ? nil : maskEase, value: deleteDialog.isRevealed)

            VStack(spacing: 0) {
                Text("删除这篇备忘录？")
                    .notesFont(size: 15, weight: .semibold)
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .padding(.top, 13)
                    .padding(.bottom, 4)

                Text(note.title)
                    .notesFont(size: 11.5, weight: .regular)
                    .foregroundStyle(muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)

                Rectangle()
                    .fill(line)
                    .frame(height: 0.5)

                HStack(spacing: 0) {
                    Button { cancelDeleteConfirmation() } label: {
                        Text("取消")
                            .notesFont(size: 13, weight: .semibold)
                            .foregroundStyle(muted)
                    }
                    .buttonStyle(NotesDialogButtonStyle(pressedFill: pressedFill))
                    .disabled(service.isBusy || deleteDialog.isDismissing)
                    .accessibilityLabel("取消删除")

                    Rectangle()
                        .fill(line)
                        .frame(width: 0.5, height: 34)

                    Button { confirmDeleteConfirmation() } label: {
                        Text("删除")
                            .notesFont(size: 13, weight: .semibold)
                            .foregroundStyle(deleteRed.opacity(service.isBusy ? 0.68 : 1))
                    }
                    .buttonStyle(NotesDialogButtonStyle(pressedFill: pressedFill))
                    .disabled(service.isBusy || deleteDialog.isDismissing)
                    .accessibilityLabel("确认删除整篇备忘录")
                }
                .frame(height: 34)
            }
            .frame(width: 236)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(line, lineWidth: 0.5)
                    )
                    .shadow(color: shadowColor, radius: shadowRadius, y: 10)
            )
            .opacity(deleteDialog.isRevealed ? 1 : 0)
            .animation(reduceMotion ? nil : contentEase, value: deleteDialog.isRevealed)
            .scaleEffect(deleteDialog.isRevealed ? 1 : 0.88)
            .animation(reduceMotion ? nil : pop, value: deleteDialog.isRevealed)
            .onAppear { deleteDialog.reveal() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cancelDeleteConfirmation() {
        guard !service.isBusy, !deleteDialog.isDismissing else { return }
        deleteDialog.dismiss { service.cancelDeleteNote() }
    }

    private func confirmDeleteConfirmation() {
        guard !service.isBusy, !deleteDialog.isDismissing else { return }
        deleteDialog.dismiss {
            Task { await service.confirmDeleteNote() }
        }
    }

    // MARK: - Shared Controls

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.white.opacity(0.10))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
            )
    }

    private func composerAction(icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.88 : 0.25))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(enabled ? 0.10 : 0.035)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func instructionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .notesFont(size: 11.5, weight: .medium)
                .foregroundStyle(.white.opacity(0.88))
                .padding(.horizontal, 10)
                .frame(height: NotesLayout.instructionButtonHeight)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.12))
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func errorLine(_ message: String) -> some View {
        Text(message)
            .notesFont(size: 11, weight: .medium)
            .foregroundStyle(Color(red: 1.0, green: 0.68, blue: 0.66))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: NotesLayout.errorLineHeight, alignment: .leading)
            .padding(.top, 5)
    }

    private func trimmedDraft(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func beginInlineTitle(_ note: IslandNote) {
        guard !service.isBusy else { return }
        drafts.inlineTitle = note.title
        service.beginEditingNoteTitle()
    }

    private func submitInlineTitle() {
        guard !service.isBusy else { return }
        let draft = drafts.inlineTitle
        Task {
            if !(await service.commitNoteTitle(draft)), service.editingNoteTitle {
                IslandWindowController.shared?.focusComposer()
            }
        }
    }

    private func beginInlineItem(_ item: IslandNoteItem) {
        guard !service.isBusy, service.editingItemID == nil else { return }
        drafts.inlineItem = item.text
        service.beginEditingItem(itemID: item.id)
    }

    private func submitInlineItem(_ item: IslandNoteItem) {
        guard !service.isBusy else { return }
        let draft = drafts.inlineItem
        Task {
            if !(await service.commitItemEdit(itemID: item.id, text: draft)), service.editingItemID == item.id {
                IslandWindowController.shared?.focusComposer()
            }
        }
    }

    private func submitTitle() {
        guard !service.isBusy else { return }
        let draft = drafts.title
        Task {
            if await service.createNote(title: draft) { drafts.title = "" }
        }
    }

    private func submitItem() {
        guard !service.isBusy else { return }
        let draft = drafts.item
        Task {
            if await service.appendItem(draft) {
                drafts.item = ""
                IslandWindowController.shared?.focusFirstTextField()
            }
        }
    }

    private func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// 与设置页同样的细分隔线；事项直接排在岛体玻璃上，不再各自套圆角底板。
private struct NotesRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.13))
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// 2 列 × 3 行的六点拖柄，24pt 命中区域，颜色跟随当前主题。
struct SixDotDragHandle: View {
    var color: Color

    var body: some View {
        Canvas { context, size in
            let dotRadius: CGFloat = 1.35
            let columnGap: CGFloat = 6.2
            let rowGap: CGFloat = 5.0
            let originX = size.width / 2 - columnGap / 2
            let originY = size.height / 2 - rowGap
            for column in 0..<2 {
                for row in 0..<3 {
                    let center = CGPoint(
                        x: originX + CGFloat(column) * columnGap,
                        y: originY + CGFloat(row) * rowGap
                    )
                    let rect = CGRect(
                        x: center.x - dotRadius,
                        y: center.y - dotRadius,
                        width: dotRadius * 2,
                        height: dotRadius * 2
                    )
                    context.fill(Path(ellipseIn: rect), with: .color(color))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
