import Foundation

/// 跨歌词源的标题/歌手匹配，避免每个平台各写一份归一化逻辑。
enum LyricsMatcher {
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

    /// 标题完全一致优先，其次标题包含 + 歌手一致。
    static func bestMatch<T>(
        title: String,
        artist: String,
        in items: [T],
        name: (T) -> String,
        artistName: (T) -> String
    ) -> T? {
        guard !title.isEmpty else { return nil }
        let nt = normalize(title)
        let requireArtist = !normalize(artist).isEmpty

        var best: (T, Double)?
        var exactTitleOnly: T?
        for item in items {
            let st = normalize(name(item))
            var score = 0.0
            let titleExact = st == nt
            if titleExact { score += 10 }
            else if st.contains(nt) || nt.contains(st) { score += 5 }
            else { continue }

            let artistMatched = artistMatches(artist, artistName(item))
            if requireArtist && !artistMatched {
                // 网易云/QQ 上同名翻唱很多；歌手对不上时仍保留标题完全一致的候选，
                // 避免 MediaRemote 的歌手字段不准导致整首歌词丢失。
                if titleExact, exactTitleOnly == nil { exactTitleOnly = item }
                continue
            }
            if artistMatched { score += 4 }

            if let current = best {
                if score > current.1 { best = (item, score) }
            } else {
                best = (item, score)
            }
        }
        return best?.0 ?? exactTitleOnly
    }
}
