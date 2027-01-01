import Foundation

/// 跨歌词源的标题/歌手/时长/版本匹配，避免每个平台各写一份归一化逻辑。
enum LyricsMatcher {
    struct Match<T> {
        let item: T
        let score: Double
    }

    static func normalize(_ s: String) -> String {
        let banned = CharacterSet(charactersIn: " -_()[]（）【】·.,!?！？")
        return s.lowercased().components(separatedBy: banned).joined()
    }

    private static func artistParts(_ value: String) -> [String] {
        let separators = CharacterSet(charactersIn: "/、,&;；，")
        return value.components(separatedBy: separators)
            .map(normalize)
            .filter { !$0.isEmpty }
    }

    static func artistMatches(_ query: String, _ candidate: String) -> Bool {
        let q = artistParts(query)
        let c = artistParts(candidate)
        guard !q.isEmpty, !c.isEmpty else { return false }
        for left in q {
            for right in c where left == right || left.contains(right) || right.contains(left) {
                return true
            }
        }
        return false
    }

    /// 去掉括号里的录制描述和结尾的版本标签，用来判断「同一首歌的不同版本」。
    static func baseTitle(_ s: String) -> String {
        var result = s
        let patterns = [
            "[（(\\[【].*?[）)】\\]]",
            "(?i)(?<![a-z])(?:live|现场|演唱会|伴奏|纯音乐|instrumental|inst|remix|dj|cover|翻唱|acoustic|demo)(?:版)?\\s*$",
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        return normalize(result)
    }

    /// Live / 伴奏 / Remix / 翻唱等版本标记；两边必须一致才加版本分。
    static func versionTags(_ title: String, album: String = "") -> Set<String> {
        let text = (title + " " + album).lowercased()
        func has(_ pattern: String) -> Bool {
            text.range(of: pattern, options: .regularExpression) != nil
        }
        var tags = Set<String>()
        if has("伴奏|纯音乐|无和声|(?<![a-z])(?:instrumental|inst|karaoke|off\\s*vocal)(?![a-z])") {
            tags.insert("instrumental")
        }
        if has("现场|演唱会|(?<![a-z])live(?![a-z])|concert") {
            tags.insert("live")
        }
        if has("混音|(?<![a-z])(?:remix|dj)(?![a-z])") {
            tags.insert("remix")
        }
        if has("翻唱|(?<![a-z])cover(?![a-z])") {
            tags.insert("cover")
        }
        if has("不插电|(?<![a-z])acoustic(?![a-z])") {
            tags.insert("acoustic")
        }
        if has("小样|(?<![a-z])demo(?![a-z])") {
            tags.insert("demo")
        }
        return tags
    }

    /// 返回按匹配可信度排序的候选；歌手信息明确时不再退回同名不同歌手的候选。
    static func ranked<T>(
        title: String,
        artist: String,
        in items: [T],
        name: (T) -> String,
        artistName: (T) -> String,
        targetDuration: Double = 0,
        targetAlbum: String = "",
        candidateDuration: ((T) -> Double)? = nil,
        candidateAlbum: ((T) -> String)? = nil
    ) -> [T] {
        rankedMatches(
            title: title,
            artist: artist,
            in: items,
            name: name,
            artistName: artistName,
            targetDuration: targetDuration,
            targetAlbum: targetAlbum,
            candidateDuration: candidateDuration,
            candidateAlbum: candidateAlbum
        ).map(\.item)
    }

    static func rankedMatches<T>(
        title: String,
        artist: String,
        in items: [T],
        name: (T) -> String,
        artistName: (T) -> String,
        targetDuration: Double = 0,
        targetAlbum: String = "",
        candidateDuration: ((T) -> Double)? = nil,
        candidateAlbum: ((T) -> String)? = nil
    ) -> [Match<T>] {
        guard !title.isEmpty else { return [] }
        let nt = normalize(title)
        let base = baseTitle(title)
        let requireArtist = !normalize(artist).isEmpty
        let targetVersion = versionTags(title, album: targetAlbum)
        let targetAlbumNorm = normalize(targetAlbum)

        var scored: [(item: T, score: Double, index: Int)] = []
        for (index, item) in items.enumerated() {
            let candidateName = name(item)
            let candidateTitle = normalize(candidateName)
            guard !nt.isEmpty, !candidateTitle.isEmpty else { continue }
            var score = 0.0
            let titleExact = candidateTitle == nt
            if titleExact {
                score += 10
            } else if !base.isEmpty, base == baseTitle(candidateName) {
                score += 8
            } else if candidateTitle.contains(nt) || nt.contains(candidateTitle) {
                score += 5
            } else {
                continue
            }

            let artistMatched = artistMatches(artist, artistName(item))
            if requireArtist && !artistMatched { continue }
            if artistMatched { score += 4 }

            let album = candidateAlbum?(item) ?? ""
            let candidateVersion = versionTags(candidateName, album: album)
            if candidateVersion == targetVersion {
                if !targetVersion.isEmpty { score += 3 }
            } else {
                score -= Double(candidateVersion.symmetricDifference(targetVersion).count) * 4
                score -= 2
            }

            if targetDuration > 0.5, let candidateDuration, candidateDuration(item) > 0.5 {
                let difference = abs(candidateDuration(item) - targetDuration)
                if difference <= 1.2 {
                    score += 5
                } else if difference <= 3 {
                    score += 3
                } else if difference <= 6 {
                    score += 1
                } else if difference <= 10 {
                    score -= 3
                } else {
                    score -= 6
                }
            }

            if !targetAlbumNorm.isEmpty, !album.isEmpty {
                let candidateAlbumNorm = normalize(album)
                if candidateAlbumNorm == targetAlbumNorm {
                    score += 2
                } else if candidateAlbumNorm.contains(targetAlbumNorm) || targetAlbumNorm.contains(candidateAlbumNorm) {
                    score += 1
                } else {
                    score -= 1
                }
            }

            scored.append((item, score, index))
        }
        return scored
            .sorted { left, right in
                left.score != right.score ? left.score > right.score : left.index < right.index
            }
            .map { Match(item: $0.item, score: $0.score) }
    }

    /// 兼容旧调用：返回排名第一的候选。
    static func bestMatch<T>(
        title: String,
        artist: String,
        in items: [T],
        name: (T) -> String,
        artistName: (T) -> String,
        targetDuration: Double = 0,
        targetAlbum: String = "",
        candidateDuration: ((T) -> Double)? = nil,
        candidateAlbum: ((T) -> String)? = nil
    ) -> T? {
        ranked(
            title: title,
            artist: artist,
            in: items,
            name: name,
            artistName: artistName,
            targetDuration: targetDuration,
            targetAlbum: targetAlbum,
            candidateDuration: candidateDuration,
            candidateAlbum: candidateAlbum
        ).first
    }
}
