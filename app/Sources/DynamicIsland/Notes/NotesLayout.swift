import AppKit
import SwiftUI

enum NotesStatus: Equatable {
    case idle
    case requesting
    case ready
    case denied
    case failed(String)
}

/// 备忘录板块按内容量高度：只测量文字与固定间距，不随屏幕截图或滚动偏移。
@MainActor
enum NotesLayout {
    static let horizontalPadding: CGFloat = 18
    static let topPadding: CGFloat = 3
    static let bottomPadding: CGFloat = 6
    static let contentWidth: CGFloat = IslandMetrics.expandedWidth - horizontalPadding * 2
    static let maximumPanelHeight: CGFloat = 360
    /// 列表面板最多按三条可见记录的完整高度撑开，其余内容在岛内纵向滚动。
    static let visibleNoteLimit = 3
    /// 详情面板按三条事项的完整高度（含标题、编辑栏和错误提示）撑开。
    static let visibleItemLimit = 3
    static let headerHeight: CGFloat = 24
    static let titleFieldHeight: CGFloat = 34
    static let composerHeight: CGFloat = 34
    static let errorLineHeight: CGFloat = 16
    static let instructionButtonHeight: CGFloat = 27
    /// 事项区最右侧留给磨砂玻璃滚动引条的窄槽。
    static let scrollbarGutter: CGFloat = 9
    /// 标题右侧有 24pt 删除按钮与 6pt 间距。
    static let titleTextWidth: CGFloat = contentWidth - 30
    /// 事项行：完成按钮 24 + 删除 24 + 拖柄 24 + 三处间距 9，不再保留卡片左右内边距。
    static let itemTextWidth: CGFloat = contentWidth - 81 - scrollbarGutter

    static func panelHeight(
        status: NotesStatus,
        notes: [IslandNote],
        hasAnyNotes: Bool? = nil,
        selectedNoteID: String?,
        editingTitle: Bool,
        editingItems: Bool,
        isCreating: Bool,
        errorMessage: String?,
        appearance: IslandAppearanceSnapshot
    ) -> CGFloat {
        let body = bodyHeight(
            status: status,
            notes: notes,
            hasAnyNotes: hasAnyNotes,
            selectedNoteID: selectedNoteID,
            editingTitle: editingTitle,
            editingItems: editingItems,
            isCreating: isCreating,
            errorMessage: errorMessage,
            appearance: appearance
        )
        let total = topPadding + bottomPadding + body
        // 列表也按实际板块高度贴合，不再用固定最小高度留出空白。
        return min(maximumPanelHeight, ceil(total))
    }

    private static func bodyHeight(
        status: NotesStatus,
        notes: [IslandNote],
        hasAnyNotes: Bool?,
        selectedNoteID: String?,
        editingTitle: Bool,
        editingItems: Bool,
        isCreating: Bool,
        errorMessage: String?,
        appearance: IslandAppearanceSnapshot
    ) -> CGFloat {
        if let id = selectedNoteID, let note = notes.first(where: { $0.id == id }) {
            return detailHeight(
                note: note,
                editingItems: editingItems,
                errorMessage: errorMessage,
                appearance: appearance
            )
        }
        var height = headerHeight + 7
        if editingTitle {
            height += titleFieldHeight
            if let errorMessage, !errorMessage.isEmpty {
                height += 5 + errorLineHeight
            }
            return height
        }

        switch status {
        case .idle, .requesting:
            height += 32
        case .denied:
            height += 33 + 7 + instructionButtonHeight
        case .failed(let reason):
            height += 33 + 7 + instructionButtonHeight
            _ = reason
        case .ready:
            let anyNotes = hasAnyNotes ?? !notes.isEmpty
            if !anyNotes {
                height += 18
            } else if notes.isEmpty {
                height += 28
            } else {
                let titleFont = appearance.notesNSFont(size: 13.5, weight: .semibold)
                let countFont = appearance.notesNSFont(size: 10.5, weight: .medium)
                let countLine = lineHeight(of: countFont)
                for note in notes.prefix(visibleNoteLimit) {
                    let textHeight = measuredHeight(note.title, font: titleFont, width: 357, maxLines: 2)
                    height += max(textHeight, countLine, 14) + 12
                }
            }
            if let errorMessage, !errorMessage.isEmpty {
                height += 5 + errorLineHeight
            }
        }
        return height
    }

    private static func detailHeight(
        note: IslandNote,
        editingItems: Bool,
        errorMessage: String?,
        appearance: IslandAppearanceSnapshot
    ) -> CGFloat {
        let titleFont = appearance.notesNSFont(size: 24, weight: .bold)
        let itemFont = appearance.notesNSFont(size: 14.5, weight: .regular)
        let hintFont = appearance.notesNSFont(size: 11.5, weight: .regular)
        var height = headerHeight + 5
        height += max(24, measuredHeight(note.title, font: titleFont, width: titleTextWidth, maxLines: 2))

        if note.items.isEmpty, !editingItems {
            height += 8 + measuredHeight("还没有事项，点右上角 ＋ 添加", font: hintFont, width: contentWidth, maxLines: 1)
        } else if !note.items.isEmpty {
            height += 7
            let orderedItems = note.items.filter { !$0.isStruck } + note.items.filter(\.isStruck)
            for item in orderedItems.prefix(visibleItemLimit) {
                // 行内的完成与删除按钮固定为 24pt 高，单行文字也必须按 24pt 起算。
                let textHeight = max(24, measuredHeight(item.text, font: itemFont, width: itemTextWidth, maxLines: nil))
                height += textHeight + 10
            }
        }
        if editingItems {
            height += 7 + composerHeight
        }
        if let errorMessage, !errorMessage.isEmpty {
            height += 5 + errorLineHeight
        }
        return height
    }

    static func lineHeight(of font: NSFont) -> CGFloat {
        ceil(font.ascender - font.descender + font.leading)
    }

    /// 估算 SwiftUI Text 在指定宽度下的高度；maxLines 用于标题的两行上限。
    static func measuredHeight(_ text: String, font: NSFont, width: CGFloat, maxLines: Int?) -> CGFloat {
        let ns = text as NSString
        let rect = ns.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let full = max(lineHeight(of: font), ceil(rect.height))
        guard let maxLines else { return full }
        let one = lineHeight(of: font)
        return min(full, ceil(one * CGFloat(maxLines) + max(0, CGFloat(maxLines - 1)) * 0.5))
    }
}
