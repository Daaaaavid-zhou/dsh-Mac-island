import Foundation

struct KugouLyricCandidate {
    let id: String
    let accessKey: String
    let name: String
    let artist: String
}

/// 酷狗匿名歌词兜底：KRC 搜索 + lyric 下载（base64）。
enum KugouLyricClient {
    static func search(_ query: String, completion: @escaping ([KugouLyricCandidate]) -> Void) {
        guard var comps = URLComponents(string: "https://krcs.kugou.com/search") else {
            completion([]); return
        }
        comps.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "mobi"),
            URLQueryItem(name: "keyword", value: query),
            URLQueryItem(name: "duration", value: ""),
            URLQueryItem(name: "hash", value: ""),
        ]
        guard let url = comps.url else { completion([]); return }
        LyricsHTTP.json(url.absoluteString, referer: "https://www.kugou.com/") { obj in
            guard let items = obj?["candidates"] as? [[String: Any]] else {
                completion([]); return
            }
            completion(items.compactMap { item in
                guard let id = stringValue(item["id"]),
                      let key = item["accesskey"] as? String,
                      !key.isEmpty else { return nil }
                return KugouLyricCandidate(
                    id: id,
                    accessKey: key,
                    name: item["song"] as? String ?? "",
                    artist: item["singer"] as? String ?? ""
                )
            })
        }
    }

    static func fetchLyric(candidate: KugouLyricCandidate, completion: @escaping (String?) -> Void) {
        guard var comps = URLComponents(string: "https://lyrics.kugou.com/download") else {
            completion(nil); return
        }
        comps.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "id", value: candidate.id),
            URLQueryItem(name: "accesskey", value: candidate.accessKey),
            URLQueryItem(name: "fmt", value: "lrc"),
            URLQueryItem(name: "charset", value: "utf8"),
        ]
        guard let url = comps.url else { completion(nil); return }
        LyricsHTTP.json(url.absoluteString, referer: "https://www.kugou.com/") { obj in
            guard let content = obj?["content"] as? String, !content.isEmpty else {
                completion(nil); return
            }
            if let data = Data(base64Encoded: content),
               let text = String(data: data, encoding: .utf8) {
                completion(text)
            } else if content.contains("[00:") {
                // 少数兼容接口直接返回未编码的 LRC。
                completion(content)
            } else {
                // 解码失败时不能把 Base64 密文当歌词显示。
                completion(nil)
            }
        }
    }

    static func bestMatch(title: String, artist: String, in candidates: [KugouLyricCandidate]) -> KugouLyricCandidate? {
        ranked(title: title, artist: artist, in: candidates).first
    }

    static func ranked(title: String, artist: String, in candidates: [KugouLyricCandidate]) -> [KugouLyricCandidate] {
        LyricsMatcher.ranked(
            title: title,
            artist: artist,
            in: candidates,
            name: { $0.name },
            artistName: { $0.artist }
        )
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let s = value as? String, !s.isEmpty { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }
}
