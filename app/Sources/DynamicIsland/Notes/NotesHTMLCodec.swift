import Foundation
import CryptoKit

struct IslandNoteItem: Identifiable, Equatable {
    let id: UUID
    var text: String
    var isStruck: Bool
    /// 仅虚拟“提醒”文件夹使用，指向 EventKit 的标识；不会写入 Apple 备忘录。
    var reminderIdentifier: String? = nil

    init(id: UUID = UUID(), text: String, isStruck: Bool = false, reminderIdentifier: String? = nil) {
        self.id = id
        self.text = text
        self.isStruck = isStruck
        self.reminderIdentifier = reminderIdentifier
    }
}

struct IslandNote: Identifiable, Equatable {
    let id: String
    var title: String
    var items: [IslandNoteItem]
    var createdAt: Date
    var modifiedAt: Date

    func hasSameContent(as other: IslandNote) -> Bool {
        title == other.title
            && items.count == other.items.count
            && zip(items, other.items).allSatisfy { $0.text == $1.text && $0.isStruck == $1.isStruck }
    }
}

/// Apple 备忘录的 HTML 片段与岛内纯文本事项之间做可逆转换。
/// 只读写专用文件夹里的正文，不保留字体、图片等其他格式。
enum NotesHTMLCodec {
    static func document(title: String, items: [IslandNoteItem]) -> String {
        var html = "<h1>\(escape(title))</h1>"
        guard !items.isEmpty else { return html }
        html += "<ul>"
        for item in items {
            let text = escape(item.text)
            html += item.isStruck ? "<li><strike>\(text)</strike></li>" : "<li>\(text)</li>"
        }
        return html + "</ul>"
    }

    static func parse(
        id: String,
        name: String,
        html: String,
        createdAt: Date,
        modifiedAt: Date
    ) -> IslandNote {
        var lines = blockContents(in: html)
            .map(parseInline)
            .filter { !$0.text.isEmpty }
        if lines.isEmpty {
            let fallback = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !fallback.isEmpty { lines = [ParsedLine(text: fallback, struck: false)] }
        }
        let title = lines.first?.text ?? "未命名备忘录"
        var occurrences: [String: Int] = [:]
        let items = lines.dropFirst().map { line -> IslandNoteItem in
            let ordinal = occurrences[line.text, default: 0]
            occurrences[line.text] = ordinal + 1
            return IslandNoteItem(
                id: stableItemID(noteID: id, text: line.text, ordinal: ordinal),
                text: line.text,
                isStruck: line.struck
            )
        }
        return IslandNote(id: id, title: title, items: Array(items), createdAt: createdAt, modifiedAt: modifiedAt)
    }

    /// Apple 备忘录每次返回的无项 ID 都没有持久意义；用笔记 id、原文和重复序号生成稳定 UUID，
    /// 这样 app 重排、轮询刷新时仍能认出同一事项，同时保留岛内的临时划线状态。
    private static func stableItemID(noteID: String, text: String, ordinal: Int) -> UUID {
        let digest = SHA256.hash(data: Data("\(noteID)|\(ordinal)|\(text)".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private struct ParsedLine {
        var text: String
        var struck: Bool
    }

    private static func blockContents(in html: String) -> [String] {
        let pattern = #"<(div|p|li|h[1-6])\b[^>]*>(.*?)</\1\s*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return [html]
        }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        if !matches.isEmpty {
            return matches.compactMap { match in
                guard match.numberOfRanges > 2 else { return nil }
                return ns.substring(with: match.range(at: 2))
            }
        }
        // 没有块标签时按换行或 <br> 分行，兼容纯文本正文。
        let lines = html
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"</(?:div|p|li|h[1-6])\s*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .components(separatedBy: .newlines)
        return lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private static func parseInline(_ html: String) -> ParsedLine {
        let brPattern = #"(?i)<br\s*/?>"#
        let normalized = html.replacingOccurrences(of: brPattern, with: "\n", options: .regularExpression)
        let tagPattern = #"<[^>]+>"#
        guard let regex = try? NSRegularExpression(pattern: tagPattern) else {
            return ParsedLine(text: decodeEntities(normalized).trimmingCharacters(in: .whitespacesAndNewlines), struck: false)
        }
        let ns = normalized as NSString
        let matches = regex.matches(in: normalized, range: NSRange(location: 0, length: ns.length))
        var strikeDepth = 0
        // Track every span, not just struck ones. A plain nested span inside a
        // line-through span must not clear the outer strike state when it closes.
        var styledStrikeStack: [Bool] = []
        var output = ""
        var totalCharacters = 0
        var struckCharacters = 0
        var cursor = 0

        func consumeText(_ raw: String) {
            let decoded = decodeEntities(raw)
            output += decoded
            let visible = decoded.filter { !$0.isWhitespace }
            totalCharacters += visible.count
            if strikeDepth > 0 || styledStrikeStack.contains(true) { struckCharacters += visible.count }
        }

        for match in matches {
            if match.range.location > cursor {
                consumeText(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            }
            let tag = ns.substring(with: match.range).lowercased()
            let closing = tag.hasPrefix("</")
            let body = tag.dropFirst(closing ? 2 : 1).drop(while: { $0.isWhitespace })
            let name = String(body.prefix(while: { $0.isLetter || $0.isNumber }))
            if ["strike", "s", "del"].contains(name) {
                if closing {
                    strikeDepth = max(0, strikeDepth - 1)
                } else if !tag.hasSuffix("/>") {
                    strikeDepth += 1
                }
            } else if name == "span" {
                if closing {
                    if !styledStrikeStack.isEmpty { styledStrikeStack.removeLast() }
                } else if !tag.hasSuffix("/>") {
                    styledStrikeStack.append(tag.contains("line-through"))
                }
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            consumeText(ns.substring(from: cursor))
        }
        let cleaned = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedLine(
            text: cleaned,
            struck: totalCharacters > 0 && struckCharacters == totalCharacters
        )
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ndash": "–", "mdash": "—", "hellip": "…", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·", "copy": "©", "reg": "®"
    ]

    private static func decodeEntities(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);"#) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed()
        var result = text
        for match in matches {
            let token = ns.substring(with: match.range(at: 1))
            var replacement: String?
            if token.hasPrefix("#x") || token.hasPrefix("#X") {
                if let value = UInt32(token.dropFirst(2), radix: 16), let scalar = UnicodeScalar(value) {
                    replacement = String(scalar)
                }
            } else if token.hasPrefix("#") {
                if let value = UInt32(token.dropFirst()), let scalar = UnicodeScalar(value) {
                    replacement = String(scalar)
                }
            } else if let named = namedEntities[token] {
                replacement = named
            }
            if let replacement, let range = Range(match.range, in: result) {
                result.replaceSubrange(range, with: replacement)
            }
        }
        return result
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
