import AppKit
import Foundation

/// 通知卡沿用原来的固定宽度，只按文字实际占用的行数纵向收缩高度。
/// 宽度测量故意比 SwiftUI 可用宽度略窄一点：临界文本宁可多留一行，也不能把正文裁掉。
enum IslandNotificationMetrics {
    /// 收起卡片：408 - 左右边距 30 - 图标 40 - 图标与文字间距 11。
    static let collapsedTextWidth: CGFloat = 322
    /// 展开行：388 - 左右内边距 20 - 右侧与箭头之间的间距和箭头宽度。
    static let expandedRowTextWidth: CGFloat = 342

    static let collapsedTopPadding: CGFloat = 14
    static let collapsedBottomPadding: CGFloat = 12
    static let collapsedHeaderHeight: CGFloat = 19
    static let collapsedLineGap: CGFloat = 3

    static let expandedRowMinHeight: CGFloat = 52
    static let expandedRowVerticalPadding: CGFloat = 20
    static let expandedRowLineGap: CGFloat = 3
    /// 展开列表一整块铺在岛面上：上边距 10 + 组头 20 + 组头与首行间距 6 + 下边距 10。
    static let expandedHeaderBlock: CGFloat = 46
    static let expandedRowGap: CGFloat = 0

    static func collapsedHeight(for message: IslandMessage, appearance: IslandAppearanceSnapshot) -> CGFloat {
        let titleFont = appearance.nsFont(size: 15, weight: .semibold)
        let bodyFont = appearance.nsFont(size: 12.3, weight: .medium)
        let title = textHeight(message.title, font: titleFont, width: collapsedTextWidth, maxLines: 1)
        let body = textHeight(message.body, font: bodyFont, width: collapsedTextWidth, maxLines: 2)
        return ceil(
            collapsedTopPadding
                + collapsedHeaderHeight
                + collapsedLineGap + title
                + collapsedLineGap + body
                + collapsedBottomPadding
        )
    }

    static func expandedRowHeight(for message: IslandMessage, appearance: IslandAppearanceSnapshot) -> CGFloat {
        let titleFont = appearance.nsFont(size: 13.5, weight: .semibold)
        let bodyFont = appearance.nsFont(size: 12.2, weight: .medium)
        let title = textHeight(message.title, font: titleFont, width: expandedRowTextWidth, maxLines: 1)
        let body = textHeight(message.body, font: bodyFont, width: expandedRowTextWidth, maxLines: 2)
        let text = title + expandedRowLineGap + body
        return ceil(max(expandedRowMinHeight, text + expandedRowVerticalPadding))
    }

    private static func textHeight(_ text: String, font: NSFont, width: CGFloat, maxLines: Int) -> CGFloat {
        // 空字符串也按一行留位，与 SwiftUI 里仍保留的 Text 行保持稳定。
        let sample = text.isEmpty ? " " : text
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let string = NSAttributedString(string: sample, attributes: attributes)
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let oneLine = string.boundingRect(
            with: CGSize(width: 100_000, height: CGFloat.greatestFiniteMagnitude),
            options: options
        ).height
        let wrapped = string.boundingRect(
            with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
            options: options
        ).height
        return ceil(min(wrapped, oneLine * CGFloat(max(1, maxLines))))
    }
}
