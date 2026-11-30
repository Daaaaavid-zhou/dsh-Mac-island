import Foundation

struct NetEaseSong {
    let id: Int64
    let name: String
    let artist: String
    let duration: Double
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

    static func search(_ query: String, completion: @escaping ([NetEaseSong]) -> Void) {
        guard var comps = URLComponents(string: "https://music.163.com/api/search/get") else {
            completion([]); return
        }
        comps.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "6"),
        ]
        guard let url = comps.url else { completion([]); return }

        request(url.absoluteString) { obj in
            guard let dict = obj as? [String: Any],
                  let result = dict["result"] as? [String: Any],
                  let songs = result["songs"] as? [[String: Any]] else {
                completion([]); return
            }
            let parsed: [NetEaseSong] = songs.compactMap { s in
                guard let id = s["id"] as? Int64 ?? (s["id"] as? Int).map(Int64.init) else { return nil }
                let artists = (s["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
                return NetEaseSong(
                    id: id,
                    name: s["name"] as? String ?? "",
                    artist: artists.joined(separator: "/"),
                    duration: (s["duration"] as? Double ?? 0) / 1000
                )
            }
            completion(parsed)
        }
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

    /// 在候选里挑最可能的那首：标题完全一致优先，其次标题包含 + 歌手一致。
    static func bestMatch(title: String, artist: String, in songs: [NetEaseSong]) -> NetEaseSong? {
        guard !title.isEmpty else { return nil }
        let nt = normalize(title)
        let na = normalize(artist)

        var best: (NetEaseSong, Double)?
        for song in songs {
            let st = normalize(song.name)
            var score = 0.0
            if st == nt { score += 10 }
            else if st.contains(nt) || nt.contains(st) { score += 5 }
            else { continue }

            let sa = normalize(song.artist)
            if !na.isEmpty && !sa.isEmpty {
                if sa.contains(na) || na.contains(sa) { score += 4 }
            }
            if let current = best {
                if score > current.1 { best = (song, score) }
            } else {
                best = (song, score)
            }
        }
        return best?.0
    }
}
