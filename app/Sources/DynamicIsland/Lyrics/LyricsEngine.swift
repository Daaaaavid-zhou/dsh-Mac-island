import Foundation
import Combine

/// 曲目变化 → 搜歌词 → 解析 → 按播放进度定位当前行。
@MainActor
final class LyricsEngine: ObservableObject {
    static let shared = LyricsEngine()

    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var loading = false
    @Published private(set) var unavailable = false
    @Published private(set) var matchedTitle = ""

    private struct ResolvedLyrics {
        let title: String
        let lines: [LyricLine]
    }

    private var cache: [String: [LyricLine]] = [:]
    private var cacheOrder: [String] = []
    private let cacheLimit = 30
    private var cancellables = Set<AnyCancellable>()
    private var currentKey = ""

    private init() {}

    func bind(to media: MediaController) {
        if Demo.enabled {
            lines = LRCParser.parse(Demo.lrc)
            unavailable = lines.isEmpty
            matchedTitle = Demo.track().title
            return
        }

        media.$nowPlaying
            .map { "\($0.title)|\($0.artist)" }
            .removeDuplicates()
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] key in
                Task { @MainActor in self?.load(for: key, media: media) }
            }
            .store(in: &cancellables)
    }

    private func load(for key: String, media: MediaController) {
        guard key != currentKey else { return }
        currentKey = key

        // 视频 / 播客 / 其他播放器拿不到曲目信息，不做歌词
        if media.nowPlaying.isExternal {
            lines = []
            unavailable = false
            loading = false
            matchedTitle = ""
            return
        }

        if let cached = cache[key] {
            touchCache(key)
            lines = cached
            unavailable = cached.isEmpty
            loading = false
            return
        }

        let title = media.nowPlaying.title
        let artist = media.nowPlaying.artist
        guard !title.isEmpty else {
            lines = []
            unavailable = false
            loading = false
            matchedTitle = ""
            return
        }

        lines = []
        unavailable = false
        loading = true

        resolveNetEase(title: title, artist: artist) { [weak self] result in
            guard let self else { return }
            if let result {
                self.apply(result, key: key)
                return
            }
            self.resolveQQ(title: title, artist: artist) { [weak self] qq in
                guard let self else { return }
                if let qq {
                    self.apply(qq, key: key)
                    return
                }
                self.resolveKugou(title: title, artist: artist) { [weak self] kugou in
                    guard let self else { return }
                    if let kugou {
                        self.apply(kugou, key: key)
                    } else {
                        self.finish(key: key, lines: [])
                    }
                }
            }
        }
    }

    private func searchMatch(title: String, artist: String, completion: @escaping (NetEaseSong?) -> Void) {
        let unique = queries(title: title, artist: artist)
        func attempt(_ index: Int) {
            guard index < unique.count else {
                completion(nil)
                return
            }
            let query = unique[index]
            NetEaseClient.search(query) { songs in
                if let match = NetEaseClient.bestMatch(title: title, artist: artist, in: songs) {
                    completion(match)
                    return
                }
                attempt(index + 1)
            }
        }
        attempt(0)
    }

    private func apply(_ result: ResolvedLyrics, key: String) {
        matchedTitle = result.title
        finish(key: key, lines: result.lines)
    }

    private func queries(title: String, artist: String) -> [String] {
        var queries: [String] = []
        queries.append(artist.isEmpty ? title : "\(title) \(artist)")

        let primary = artist.components(separatedBy: CharacterSet(charactersIn: "/、,&;；，"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        if let primary, primary != artist {
            queries.append("\(title) \(primary)")
        }
        if !artist.isEmpty {
            queries.append(title)
        }

        var seen = Set<String>()
        return queries.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func resolveNetEase(title: String, artist: String, completion: @escaping (ResolvedLyrics?) -> Void) {
        searchMatch(title: title, artist: artist) { match in
            guard let match else {
                Task { @MainActor in completion(nil) }
                return
            }
            NetEaseClient.fetchLyric(id: match.id) { raw in
                let parsed = raw.map { LRCParser.parse($0) } ?? []
                let usable = LRCParser.isPlaceholder(parsed) ? [] : parsed
                let result = usable.isEmpty ? nil : ResolvedLyrics(title: match.name, lines: usable)
                Task { @MainActor in completion(result) }
            }
        }
    }

    private func resolveQQ(title: String, artist: String, completion: @escaping (ResolvedLyrics?) -> Void) {
        let unique = queries(title: title, artist: artist)
        func attempt(_ index: Int) {
            guard index < unique.count else {
                Task { @MainActor in completion(nil) }
                return
            }
            let query = unique[index]
            QQMusicClient.search(query) { songs in
                guard let match = QQMusicClient.bestMatch(title: title, artist: artist, in: songs) else {
                    attempt(index + 1)
                    return
                }
                QQMusicClient.fetchLyric(mid: match.mid) { raw in
                    let parsed = raw.map { LRCParser.parse($0) } ?? []
                    let usable = LRCParser.isPlaceholder(parsed) ? [] : parsed
                    if usable.isEmpty {
                        attempt(index + 1)
                        return
                    }
                    let result = ResolvedLyrics(title: match.name, lines: usable)
                    Task { @MainActor in completion(result) }
                }
            }
        }
        attempt(0)
    }

    private func resolveKugou(title: String, artist: String, completion: @escaping (ResolvedLyrics?) -> Void) {
        let unique = queries(title: title, artist: artist)
        func attempt(_ index: Int) {
            guard index < unique.count else {
                Task { @MainActor in completion(nil) }
                return
            }
            let query = unique[index]
            KugouLyricClient.search(query) { candidates in
                guard let match = KugouLyricClient.bestMatch(title: title, artist: artist, in: candidates) else {
                    attempt(index + 1)
                    return
                }
                KugouLyricClient.fetchLyric(candidate: match) { raw in
                    let parsed = raw.map { LRCParser.parse($0) } ?? []
                    let usable = LRCParser.isPlaceholder(parsed) ? [] : parsed
                    if usable.isEmpty {
                        attempt(index + 1)
                        return
                    }
                    let result = ResolvedLyrics(title: match.name, lines: usable)
                    Task { @MainActor in completion(result) }
                }
            }
        }
        attempt(0)
    }

    private func finish(key: String, lines newLines: [LyricLine]) {
        if newLines.isEmpty {
            cache.removeValue(forKey: key)
            cacheOrder.removeAll { $0 == key }
        } else {
            cache[key] = newLines
            touchCache(key)
            while cacheOrder.count > cacheLimit {
                cache.removeValue(forKey: cacheOrder.removeFirst())
            }
        }
        guard key == currentKey else { return }
        lines = newLines
        unavailable = newLines.isEmpty
        loading = false
    }

    private func touchCache(_ key: String) {
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
    }

    /// 当前应高亮的行号，二分查找。
    func index(at time: Double) -> Int {
        guard !lines.isEmpty else { return 0 }
        var low = 0, high = lines.count - 1, result = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time + 0.15 {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }
}