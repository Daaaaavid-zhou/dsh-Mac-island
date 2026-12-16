import Foundation

struct QQMusicSong {
    let mid: String
    let name: String
    let artist: String
}

/// QQ 音乐匿名歌词兜底：smartbox 搜索 + 旧版 lyric 接口。
/// 只依赖公开网页接口，不读取用户登录态。
enum QQMusicClient {
    static func search(_ query: String, completion: @escaping ([QQMusicSong]) -> Void) {
        guard var comps = URLComponents(string: "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg") else {
            completion([]); return
        }
        comps.queryItems = [
            URLQueryItem(name: "key", value: query),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "g_tk", value: "5381"),
            URLQueryItem(name: "loginUin", value: "0"),
            URLQueryItem(name: "hostUin", value: "0"),
            URLQueryItem(name: "inCharset", value: "utf8"),
            URLQueryItem(name: "outCharset", value: "utf-8"),
            URLQueryItem(name: "notice", value: "0"),
            URLQueryItem(name: "platform", value: "yqq.json"),
            URLQueryItem(name: "needNewCode", value: "0"),
        ]
        guard let url = comps.url else { completion([]); return }
        LyricsHTTP.json(url.absoluteString, referer: "https://y.qq.com/") { obj in
            guard let data = obj?["data"] as? [String: Any],
                  let song = data["song"] as? [String: Any],
                  let items = song["itemlist"] as? [[String: Any]] else {
                completion([]); return
            }
            completion(items.compactMap { item in
                guard let mid = item["mid"] as? String, !mid.isEmpty else { return nil }
                return QQMusicSong(
                    mid: mid,
                    name: item["name"] as? String ?? "",
                    artist: item["singer"] as? String ?? ""
                )
            })
        }
    }

    static func fetchLyric(mid: String, completion: @escaping (String?) -> Void) {
        guard var comps = URLComponents(string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg") else {
            completion(nil); return
        }
        comps.queryItems = [
            URLQueryItem(name: "songmid", value: mid),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "nobase64", value: "1"),
        ]
        guard let url = comps.url else { completion(nil); return }
        LyricsHTTP.json(url.absoluteString, referer: "https://y.qq.com/") { obj in
            guard let text = obj?["lyric"] as? String, !text.isEmpty else {
                completion(nil); return
            }
            completion(decodeEntities(text))
        }
    }

    static func bestMatch(title: String, artist: String, in songs: [QQMusicSong]) -> QQMusicSong? {
        ranked(title: title, artist: artist, in: songs).first
    }

    static func ranked(title: String, artist: String, in songs: [QQMusicSong]) -> [QQMusicSong] {
        LyricsMatcher.ranked(
            title: title,
            artist: artist,
            in: songs,
            name: { $0.name },
            artistName: { $0.artist }
        )
    }

    private static func decodeEntities(_ text: String) -> String {
        let map = [
            "&apos;": "'", "&#39;": "'", "&quot;": "\"",
            "&amp;": "&", "&lt;": "<", "&gt;": ">",
            "&#10;": "\n", "&#13;": "\r",
        ]
        var result = text
        for (key, value) in map {
            result = result.replacingOccurrences(of: key, with: value)
        }
        return result
    }
}
