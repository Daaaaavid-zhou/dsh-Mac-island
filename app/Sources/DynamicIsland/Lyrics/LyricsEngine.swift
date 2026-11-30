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

    private var cache: [String: [LyricLine]] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var currentKey = ""
    private var inFlight = false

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
            lines = cached
            unavailable = cached.isEmpty
            return
        }

        let title = media.nowPlaying.title
        let artist = media.nowPlaying.artist
        guard !title.isEmpty else {
            lines = []
            unavailable = false
            matchedTitle = ""
            return
        }

        lines = []
        unavailable = false
        loading = true
        inFlight = true

        NetEaseClient.search("\(title) \(artist)") { [weak self] songs in
            guard let self else { return }
            guard let match = NetEaseClient.bestMatch(title: title, artist: artist, in: songs) else {
                Task { @MainActor in self.finish(key: key, lines: []) }
                return
            }
            NetEaseClient.fetchLyric(id: match.id) { raw in
                let parsed = raw.map { LRCParser.parse($0) } ?? []
                let usable = LRCParser.isPlaceholder(parsed) ? [] : parsed
                Task { @MainActor in
                    self.matchedTitle = match.name
                    self.finish(key: key, lines: usable)
                }
            }
        }
    }

    private func finish(key: String, lines newLines: [LyricLine]) {
        cache[key] = newLines
        guard key == currentKey else { return }
        lines = newLines
        unavailable = newLines.isEmpty
        loading = false
        inFlight = false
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