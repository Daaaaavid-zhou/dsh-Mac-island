import Foundation

struct NetEaseSong {
    let id: Int64
    let name: String
    let artist: String
    let duration: Double
    let album: String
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
            album: album?["name"] as? String ?? "",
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

    /// 用标题 + 歌手 + 时长 + 专辑 + 版本标记排序候选。
    /// 网易云的时长与专辑来自接口的 dt / al.name，能有效区分同名原版、Live 和伴奏。
    static func ranked(
        title: String,
        artist: String,
        duration: Double,
        album: String,
        in songs: [NetEaseSong]
    ) -> [NetEaseSong] {
        rankedMatches(title: title, artist: artist, duration: duration, album: album, in: songs).map(\.item)
    }

    static func rankedMatches(
        title: String,
        artist: String,
        duration: Double,
        album: String,
        in songs: [NetEaseSong]
    ) -> [LyricsMatcher.Match<NetEaseSong>] {
        LyricsMatcher.rankedMatches(
            title: title,
            artist: artist,
            in: songs,
            name: { $0.name },
            artistName: { $0.artist },
            targetDuration: duration,
            targetAlbum: album,
            candidateDuration: { $0.duration },
            candidateAlbum: { $0.album }
        )
    }

    static func bestMatch(title: String, artist: String, in songs: [NetEaseSong]) -> NetEaseSong? {
        ranked(title: title, artist: artist, duration: 0, album: "", in: songs).first
    }
}
