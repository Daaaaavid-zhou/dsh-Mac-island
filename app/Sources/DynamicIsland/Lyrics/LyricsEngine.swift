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

    private var cache: [String: ResolvedLyrics] = [:]
    private var cacheOrder: [String] = []
    private let cacheLimit = 30
    private var cancellables = Set<AnyCancellable>()
    private var currentKey = ""

    private init() {}

    /// 设置页预览用的独立歌词实例，不订阅真实媒体数据。
    static func makePreview() -> LyricsEngine {
        let engine = LyricsEngine()
        engine.lines = LRCParser.parse(Demo.lrc)
        engine.matchedTitle = Demo.track().title
        return engine
    }

    func bind(to media: MediaController) {
        if Demo.enabled {
            lines = LRCParser.parse(Demo.lrc)
            unavailable = lines.isEmpty
            matchedTitle = Demo.track().title
            return
        }

        media.$nowPlaying
            .map { track in
                let duration = track.duration > 0.5 ? String(Int((track.duration * 10).rounded())) : "0"
                return "\(track.title)|\(track.artist)|\(duration)|\(track.neteaseSongID)"
            }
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
            matchedTitle = cached.title
            lines = cached.lines
            unavailable = cached.lines.isEmpty
            loading = false
            return
        }

        let title = media.nowPlaying.title
        let artist = media.nowPlaying.artist
        let duration = media.nowPlaying.duration
        let album = media.nowPlaying.album
        let songID = media.nowPlaying.neteaseSongID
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

        resolveNetEase(
            title: title,
            artist: artist,
            duration: duration,
            album: album,
            songId: songID
        ) { [weak self] result in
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
                        self.finish(key: key, title: "", lines: [])
                    }
                }
            }
        }
    }

    private nonisolated func searchNetEase(
        title: String,
        artist: String,
        duration: Double,
        album: String,
        completion: @escaping ([NetEaseSong]) -> Void
    ) {
        let unique = queries(title: title, artist: artist)
        guard !unique.isEmpty else {
            completion([])
            return
        }
        let collector = SongCollector()
        let group = DispatchGroup()
        for query in unique {
            group.enter()
            NetEaseClient.search(query) { songs in
                collector.append(songs)
                group.leave()
            }
        }
        group.notify(queue: .global(qos: .userInitiated)) {
            let ranked = NetEaseClient.rankedMatches(
                title: title,
                artist: artist,
                duration: duration,
                album: album,
                in: collector.snapshot()
            )
            let top = ranked.first?.score ?? 0
            completion(ranked.filter { $0.score >= top - 6 }.prefix(3).map(\.item))
        }
    }

    private final class SongCollector {
        private let lock = NSLock()
        private var songs: [Int64: NetEaseSong] = [:]

        func append(_ items: [NetEaseSong]) {
            lock.lock()
            for song in items { songs[song.id] = song }
            lock.unlock()
        }

        func snapshot() -> [NetEaseSong] {
            lock.lock()
            defer { lock.unlock() }
            return Array(songs.values)
        }
    }

    private func apply(_ result: ResolvedLyrics, key: String) {
        guard key == currentKey else { return }
        matchedTitle = result.title
        finish(key: key, title: result.title, lines: result.lines)
    }

    private nonisolated func queries(title: String, artist: String) -> [String] {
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

    private nonisolated func resolveNetEase(
        title: String,
        artist: String,
        duration: Double,
        album: String,
        songId: Int64,
        completion: @escaping (ResolvedLyrics?) -> Void
    ) {
        func usable(_ raw: String?, title: String) -> ResolvedLyrics? {
            let parsed = raw.map { LRCParser.parse($0) } ?? []
            let lines = LRCParser.isPlaceholder(parsed) ? [] : parsed
            return lines.isEmpty ? nil : ResolvedLyrics(title: title, lines: lines)
        }
        func search() {
            searchNetEase(title: title, artist: artist, duration: duration, album: album) { ranked in
                func attempt(_ index: Int) {
                    guard index < ranked.count else {
                        Task { @MainActor in completion(nil) }
                        return
                    }
                    let match = ranked[index]
                    NetEaseClient.fetchLyric(id: match.id) { raw in
                        if let result = usable(raw, title: match.name) {
                            Task { @MainActor in completion(result) }
                        } else {
                            attempt(index + 1)
                        }
                    }
                }
                attempt(0)
            }
        }
        if songId > 0 {
            NetEaseClient.fetchLyric(id: songId) { raw in
                if let result = usable(raw, title: title) {
                    Task { @MainActor in completion(result) }
                } else {
                    search()
                }
            }
        } else {
            search()
        }
    }

    private nonisolated func resolveQQ(title: String, artist: String, completion: @escaping (ResolvedLyrics?) -> Void) {
        let unique = queries(title: title, artist: artist)
        func attempt(_ index: Int) {
            guard index < unique.count else {
                Task { @MainActor in completion(nil) }
                return
            }
            let query = unique[index]
            QQMusicClient.search(query) { songs in
                let matches = QQMusicClient.ranked(title: title, artist: artist, in: songs)
                func tryMatch(_ matchIndex: Int) {
                    guard matchIndex < matches.count, matchIndex < 3 else {
                        attempt(index + 1)
                        return
                    }
                    let match = matches[matchIndex]
                    QQMusicClient.fetchLyric(mid: match.mid) { raw in
                        let parsed = raw.map { LRCParser.parse($0) } ?? []
                        let usable = LRCParser.isPlaceholder(parsed) ? [] : parsed
                        if usable.isEmpty {
                            tryMatch(matchIndex + 1)
                            return
                        }
                        let result = ResolvedLyrics(title: match.name, lines: usable)
                        Task { @MainActor in completion(result) }
                    }
                }
                tryMatch(0)
            }
        }
        attempt(0)
    }

    private nonisolated func resolveKugou(title: String, artist: String, completion: @escaping (ResolvedLyrics?) -> Void) {
        let unique = queries(title: title, artist: artist)
        func attempt(_ index: Int) {
            guard index < unique.count else {
                Task { @MainActor in completion(nil) }
                return
            }
            let query = unique[index]
            KugouLyricClient.search(query) { candidates in
                let matches = KugouLyricClient.ranked(title: title, artist: artist, in: candidates)
                func tryMatch(_ matchIndex: Int) {
                    guard matchIndex < matches.count, matchIndex < 3 else {
                        attempt(index + 1)
                        return
                    }
                    let match = matches[matchIndex]
                    KugouLyricClient.fetchLyric(candidate: match) { raw in
                        let parsed = raw.map { LRCParser.parse($0) } ?? []
                        let usable = LRCParser.isPlaceholder(parsed) ? [] : parsed
                        if usable.isEmpty {
                            tryMatch(matchIndex + 1)
                            return
                        }
                        let result = ResolvedLyrics(title: match.name, lines: usable)
                        Task { @MainActor in completion(result) }
                    }
                }
                tryMatch(0)
            }
        }
        attempt(0)
    }

    private func finish(key: String, title: String, lines newLines: [LyricLine]) {
        if newLines.isEmpty {
            cache.removeValue(forKey: key)
            cacheOrder.removeAll { $0 == key }
        } else {
            cache[key] = ResolvedLyrics(title: title, lines: newLines)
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
