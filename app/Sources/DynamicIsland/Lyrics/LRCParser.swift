import Foundation

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double
    let text: String
}

enum LRCParser {
    private static func parseTimestamp(_ tag: String) -> Double? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        guard let minutes = Double(parts[0]) else { return nil }

        var secondsPart = String(parts[1])
        var millis: Double = 0
        if parts.count >= 3 {
            // 少数平台写成 [mm:ss:SSS]
            millis = Double(parts[2]) ?? 0
            if String(parts[2]).count <= 2 { millis *= 10 }
        }
        if let dot = secondsPart.firstIndex(of: ".") {
            let ms = String(secondsPart[secondsPart.index(after: dot)...])
            secondsPart = String(secondsPart[..<dot])
            millis = Double(ms) ?? 0
            if ms.count == 2 { millis *= 10 } else if ms.count == 1 { millis *= 100 }
        }
        guard let seconds = Double(secondsPart) else { return nil }
        return minutes * 60 + seconds + millis / 1000
    }

    /// 解析标准 LRC，支持一行多时间标签、offset 标签、纯伴奏行。
    static func parse(_ raw: String) -> [LyricLine] {
        var entries: [(Double, String)] = []
        var offsetSeconds: Double = 0

        for rawLine in raw.components(separatedBy: .newlines) {
            var remainder = rawLine.trimmingCharacters(in: .whitespaces)
            guard remainder.hasPrefix("[") else { continue }
            var stamps: [Double] = []

            while remainder.hasPrefix("["), let close = remainder.firstIndex(of: "]") {
                let tag = String(remainder[remainder.index(after: remainder.startIndex)..<close])
                remainder = String(remainder[remainder.index(after: close)...])
                if tag.hasPrefix("offset:") {
                    if let v = Double(tag.dropFirst("offset:".count)) { offsetSeconds = v / 1000 }
                } else if let t = parseTimestamp(tag) {
                    stamps.append(t)
                }
            }

            let text = remainder.trimmingCharacters(in: .whitespaces)
            for t in stamps { entries.append((t, text)) }
        }

        let sorted = entries
            .map { ($0.0 + offsetSeconds, $0.1) }
            .sorted { $0.0 < $1.0 }

        var result: [LyricLine] = []
        var lastTime: Double = -1
        for (index, item) in sorted.enumerated() {
            if isCredit(item.1) { continue }
            if abs(item.0 - lastTime) < 0.001 && !result.isEmpty {
                // 同一时间戳的第二行通常是翻译；合并而不是丢掉。
                guard !item.1.isEmpty else { continue }
                let previous = result[result.count - 1]
                if previous.text != item.1 {
                    let merged = previous.text.isEmpty ? item.1 : previous.text + "\n" + item.1
                    result[result.count - 1] = LyricLine(id: previous.id, time: previous.time, text: merged)
                }
                continue
            }
            // 第一行若是空占位，交给 isPlaceholder 判断；中段空行代表间奏。
            if item.1.isEmpty && result.isEmpty { continue }
            lastTime = item.0
            result.append(LyricLine(id: index, time: item.0, text: item.1))
        }
        return result
    }

    private static let creditHeads = ["作词", "作曲", "编曲", "制作人", "出品", "监制", "混音", "母带", "录音", "和声", "吉他", "贝斯", "鼓", "键盘", "统筹", "企划", "发行", "人声", "配唱", "词", "曲"]

    /// 网易云 LRC 里混着「作词 : xxx」这类制作信息行，会在播放时一闪而过，过滤掉更干净。
    private static func isCredit(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let colon = trimmed.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return false }
        let head = trimmed[trimmed.startIndex..<colon].trimmingCharacters(in: .whitespaces)
        guard !head.isEmpty, head.count <= 6 else { return false }
        return creditHeads.contains(head)
    }

    /// 网易云无版权曲目会返回单行占位，必须识别出来，否则会显示一行假歌词。
    static func isPlaceholder(_ lines: [LyricLine]) -> Bool {
        guard lines.count <= 1 else { return false }
        guard let only = lines.first else { return true }
        return only.text.contains("暂无歌词") || only.text.isEmpty
    }
}
