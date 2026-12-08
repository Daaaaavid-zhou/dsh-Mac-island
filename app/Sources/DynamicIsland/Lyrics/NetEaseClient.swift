import Foundation

struct NetEaseSong {
    let id: Int64
    let name: String
    let artist: String
    let duration: Double
    /// 云搜索返回 al.picUrl，旧接口返回 album.picUrl；第三方播放器没有封面时用它兜底。
    let coverURL: String?
}

/// 网易云公开接口（匿名可用，必须带 Referer，否则 403）。
enum NetEaseClient {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    private static func request(_ url: String, completion: @escaping (Any?) -> Void) {
        guard let u = URL(string: url) else { completion(nil); return }
        var req = URLRequest(url: u)
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        session.dataTask(with: req) { data, _, _ in
            guard let data, let obj = try? JSONSerialization.jsonObject(with: data) else {
                completion(nil); return
            }
            completion(obj)
        }.resume()
    }

    /// 优先云搜索：曲库更全，能搜到 search/get 漏掉的歌；失败或空结果再回退旧接口。
    static func search(_ query: String, completion: @escaping ([NetEaseSong]) -> Void) {
        cloudSearch(query) { songs in
            if !songs.isEmpty {
                completion(songs)
                return
            }
            legacySearch(query, completion: completion)
        }
    }

    private static func cloudSearch(_ query: String, completion: @escaping ([NetEaseSong]) -> Void) {
        guard var comps = URLComponents(string: "https://music.163.com/api/cloudsearch/pc") else {
            completion([]); return
        }
        comps.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "offset", value: "0"),
        ]
        guard let url = comps.url else { completion([]); return }

        request(url.absoluteString) { obj in
            guard let dict = obj as? [String: Any],
                  let result = dict["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else {
                completion([]); return
            }
            completion(songs.compactMap(parseSong))
        }
    }

    private static func legacySearch(_ query: String, completion: @escaping ([NetEaseSong]) -> Void) {
        guard var comps = URLComponents(string: "https://music.163.com/api/search/get") else {
            completion([]); return
        }
        comps.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "50"),
        ]
        guard let url = comps.url else { completion([]); return }

        request(url.absoluteString) { obj in
            guard let dict = obj as? [String: Any],
                  let result = dict["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else {
                completion([]); return
            }
            completion(songs.compactMap(parseSong))
        }
    }

    private static func parseSong(_ s: [String: Any]) -> NetEaseSong? {
        guard let id = songID(s["id"]) else { return nil }
        let artists = (s["ar"] as? [[String: Any]]) ?? (s["artists"] as? [[String: Any]]) ?? []
        let names = artists.compactMap { $0["name"] as? String }
        let album = (s["al"] as? [String: Any]) ?? (s["album"] as? [String: Any])
        return NetEaseSong(
            id: id,
            name: s["name"] as? String ?? "",
            artist: names.joined(separator: "/"),
            duration: milliseconds(s["dt"] ?? s["duration"]) / 1000,
            coverURL: album?["picUrl"] as? String
        )
    }

    private static func songID(_ value: Any?) -> Int64? {
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String { return Int64(s) }
        return nil
    }

    private static func milliseconds(_ value: Any?) -> Double {
        if let n = value as? NSNumber { return n.doubleValue }
        return 0
    }

    static func fetchLyric(id: Int64, completion: @escaping (String?) -> Void) {
        request("https://music.163.com/api/song/lyric?id=\(id)&lv=-1&kv=-1&tv=-1") { obj in
            guard let dict = obj as? [String: Any],
                  let lrc = dict["lrc"] as? [String: Any],
                  let text = lrc["lyric"] as? String else {
                completion(nil); return
            }
            completion(text)
        }
    }

    // MARK: - 匹配

    private static func normalize(_ s: String) -> String {
        let banned = CharacterSet(charactersIn: " -_()[]（）【】·.,!?！？")
        return s.lowercased().components(separatedBy: banned).joined()
    }

    private static func artistParts(_ value: String) -> [String] {
        let separators = CharacterSet(charactersIn: "/、,&;；，")
        return value.components(separatedBy: separators)
            .map(normalize)
            .filter { !$0.isEmpty }
    }

    private static func artistMatches(_ query: String, _ candidate: String) -> Bool {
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

    /// 在候选里挑最可能的那首：标题完全一致优先，其次标题包含 + 歌手一致。
    /// 歌手信息存在时必须是同一位/同一组艺人，避免拿同名其他歌的歌词。
    static func bestMatch(title: String, artist: String, in songs: [NetEaseSong]) -> NetEaseSong? {
        guard !title.isEmpty else { return nil }
        let nt = normalize(title)
        let requireArtist = !normalize(artist).isEmpty

        var best: (NetEaseSong, Double)?
        for song in songs {
            let st = normalize(song.name)
            var score = 0.0
            if st == nt { score += 10 }
            else if st.contains(nt) || nt.contains(st) { score += 5 }
            else { continue }

            let artistMatched = artistMatches(artist, song.artist)
            if requireArtist && !artistMatched { continue }
            if artistMatched { score += 4 }

            if let current = best {
                if score > current.1 { best = (song, score) }
            } else {
                best = (song, score)
            }
        }
        return best?.0
    }
}
