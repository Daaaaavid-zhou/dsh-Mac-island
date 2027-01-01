import AppKit
import Combine
import Foundation

@MainActor
extension MediaController {
    // MARK: - Apple Music / Spotify

    func startScriptedPolling() {
        guard scriptedTimer == nil else { return }
        let timer = Timer(timeInterval: 1.2, repeats: true) { _ in
            MainActor.assumeIsolated { MediaController.shared.pollScripted() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        scriptedTimer = timer
        pollScripted()
    }

    func pollScripted() {
        guard !scriptedPolling else { return }
        scriptedPolling = true
        let group = DispatchGroup()

        if appleMusic.isRunning {
            group.enter()
            appleMusic.snapshot { [weak self] track in
                self?.latestAppleMusic = track
                group.leave()
            }
        } else {
            latestAppleMusic = nil
        }
        if spotify.isRunning {
            group.enter()
            spotify.snapshot { [weak self] track in
                self?.latestSpotify = track
                group.leave()
            }
        } else {
            latestSpotify = nil
        }
        if MediaRemoteMusicRemote.shared.isRunning {
            group.enter()
            MediaRemoteMusicRemote.shared.snapshot { [weak self] track in
                self?.latestThirdParty = track
                group.leave()
            }
        } else {
            latestThirdParty = nil
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            self.scriptedPolling = false
            self.acceptScripted()
        }
    }

    /// 脚本源暂停时把最后一首留给 applyPriority；播放器还在运行就显示暂停态。
    func acceptScripted() {
        let playing = [latestThirdParty, latestAppleMusic, latestSpotify]
            .compactMap { $0 }
            .first { $0.playing }
        guard let playing else {
            scriptedHold = pausedScriptedTrack()
            recompute()
            return
        }
        scriptedHold = playing
        applyPriority()
    }

    /// 当前暂停的脚本曲目；优先当前源，其次任一仍在运行的脚本播放器。
    func pausedScriptedTrack() -> ScriptedTrack? {
        if let current = scriptedTrack(for: currentSourceID), current.hasTrack, !current.playing {
            return current
        }
        // MediaRemote 暂停后有时不再提供元数据；上一首的暂停快照还能用。
        if let hold = scriptedHold, hold.hasTrack, !hold.playing,
           isRunningMediaPlayer(hold.bundleID) {
            return hold
        }
        return [latestThirdParty, latestAppleMusic, latestSpotify]
            .compactMap { $0 }
            .first { $0.hasTrack && !$0.playing && isRunningMediaPlayer($0.bundleID) }
    }

    /// 当前脚本源的最新快照；用来判断某个正在出声的应用是不是已经暂停的脚本源。
    func scriptedTrack(for bundleID: String) -> ScriptedTrack? {
        if bundleID == appleMusic.bundleID { return latestAppleMusic }
        if bundleID == spotify.bundleID { return latestSpotify }
        if MediaRemoteMusicRemote.supportedBundleIDs.contains(bundleID) { return latestThirdParty }
        return nil
    }

    func applyScripted(_ track: ScriptedTrack) {
        guard track.hasTrack else { return }
        placeholderWork?.cancel()
        placeholderWork = nil
        usingNetease = false
        usingScripted = true
        stopBiliPolling()

        if currentSourceID == track.bundleID,
           nowPlaying.title == track.title,
           nowPlaying.artist == track.artist {
            var next = nowPlaying
            next.duration = track.duration
            // 播放中本地 tick 才是平滑时钟；轮询值只在明显漂移、暂停或换曲时校准。
            // 之前每 1.2 秒都用 MediaRemote 的整数秒值覆盖，进度条会周期性跳一下。
            let localElapsed = baseElapsed + Date().timeIntervalSince(baseStamp) * nowPlaying.rate
            // QQ 音乐暂停时会短暂把 ElapsedTime 报成 0 或上一个旧值；
            // 只要本地时钟明显更靠前，就保留本地位置，避免进度条往回跳。
            let snapElapsed: Double
            if !track.playing, localElapsed > track.elapsed + 1 {
                snapElapsed = min(localElapsed, track.duration > 0 ? track.duration : localElapsed)
            } else {
                snapElapsed = track.elapsed
            }
            let needsSnap = !track.playing
                || abs(track.elapsed - localElapsed) > 0.75
                || abs(track.duration - nowPlaying.duration) > 0.5
            if needsSnap {
                next.elapsed = snapElapsed
                baseElapsed = snapElapsed
                baseStamp = Date()
            }
            next.rate = track.playing ? 1 : 0
            var artworkChanged = false
            if next.artwork == nil, let data = track.artworkData, let image = NSImage(data: data) {
                next.artwork = image
                next.artworkIsPlaceholder = false
                artworkChanged = true
            }
            if next.duration != nowPlaying.duration
                || next.elapsed != nowPlaying.elapsed
                || next.rate != nowPlaying.rate
                || artworkChanged {
                nowPlaying = next
                if artworkChanged { updateAccent(next.artwork) }
            }
            return
        }

        // 换播放器时哪怕还是同一首歌，封面也属于各自的源：必须丢弃上一个源的封面重新取。
        let sourceChanged = currentSourceID != track.bundleID
        currentSourceID = track.bundleID
        baseElapsed = track.elapsed
        baseStamp = Date()

        var next = nowPlaying
        if sourceChanged || next.title != track.title || next.artist != track.artist {
            next = NowPlaying()
            // 新曲目 / 新源必须重新取封面，否则切回同一首时会沿用旧的 artworkKey，
            // 封面和音波颜色都停在上一首 / 上一个播放器上。
            artworkKey = ""
            artworkTask?.cancel()
        }
        next.title = track.title
        next.artist = track.artist
        next.album = track.album
        next.duration = track.duration
        next.elapsed = track.elapsed
        next.rate = track.playing ? 1 : 0
        // appName 留空：脚本源有完整曲目，按普通曲目显示封面、歌词和完整控制。
        next.appName = ""
        // MediaRemote 随曲目带来的封面最准，优先使用；没有时才先放 App 图标占位。
        if let data = track.artworkData, let image = NSImage(data: data) {
            next.artwork = image
            next.artworkIsPlaceholder = false
        } else if next.artwork == nil,
                  let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.bundleID) {
            next.artwork = NSWorkspace.shared.icon(forFile: appURL.path)
            next.artworkIsPlaceholder = true
        }
        nowPlaying = next
        updateAccent(next.artwork)
        loadArtwork(for: track)
    }

    func loadArtwork(for track: ScriptedTrack) {
        let key = "\(track.kind.rawValue)|\(track.title)|\(track.artist)"
        guard key != artworkKey else { return }
        artworkKey = key
        artworkTask?.cancel()

        // 系统 Now Playing 自带的封面优先级最高：不用再猜歌名，也不会配错图。
        if let data = track.artworkData, let image = NSImage(data: data) {
            nowPlaying.artwork = image
            nowPlaying.artworkIsPlaceholder = false
            updateAccent(image)
            return
        }
        if let url = track.artworkURL {
            if track.kind == .mediaRemote {
                downloadArtwork(url, key: key) { [weak self] in
                    self?.loadITunesArtwork(for: track, key: key)
                }
            } else {
                downloadArtwork(url, key: key)
            }
            return
        }
        switch track.kind {
        case .appleMusic:
            // 先用 Music.app 自己保存的封面（本地文件和流媒体曲目都有原图），
            // 拿不到时才退回 iTunes 商店，并且必须歌名对得上，避免配错同名歌曲的封面。
            appleMusic.artwork { [weak self] image in
                guard let self, self.artworkKey == key else { return }
                if let image {
                    self.nowPlaying.artwork = image
                    self.nowPlaying.artworkIsPlaceholder = false
                    self.updateAccent(image)
                    return
                }
                self.loadITunesArtwork(for: track, key: key)
            }
        case .mediaRemote:
            loadNetEaseArtwork(for: track, key: key)
        case .spotify:
            return
        }
    }

    /// 三方播放器没有随 Now Playing 暴露封面时，按歌名/歌手找网易云封面。
    /// 找不到或下载失败再退回 iTunes；宁可保留 App 图标也不配错图。
    private func loadNetEaseArtwork(for track: ScriptedTrack, key: String) {
        let query = track.artist.isEmpty ? track.title : "\(track.title) \(track.artist)"
        NetEaseClient.search(query) { [weak self] songs in
            let match = NetEaseClient.bestMatch(title: track.title, artist: track.artist, in: songs)
            let rawURL = match?.coverURL?.replacingOccurrences(of: "http://", with: "https://")
            DispatchQueue.main.async {
                guard let self, self.artworkKey == key else { return }
                if let rawURL, let url = URL(string: rawURL) {
                    self.downloadArtwork(url, key: key) { [weak self] in
                        self?.loadITunesArtwork(for: track, key: key)
                    }
                } else {
                    self.loadITunesArtwork(for: track, key: key)
                }
            }
        }
    }

    /// 最后一级封面兜底：iTunes 商店。仍要求歌名完全一致。
    private func loadITunesArtwork(for track: ScriptedTrack, key: String) {
        iTunesArtworkURL(title: track.title, artist: track.artist) { [weak self] url in
            guard let self, self.artworkKey == key, let url else { return }
            self.downloadArtwork(url, key: key)
        }
    }

    func iTunesArtworkURL(title: String, artist: String, completion: @escaping (URL?) -> Void) {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: artist.isEmpty ? title : "\(title) \(artist)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5"),
            // 中国区商店对不少中文歌返回空结果；美区目录通常能查到同一张封面。
            URLQueryItem(name: "country", value: "us")
        ]
        guard let url = components?.url else {
            completion(nil)
            return
        }
        let wantedTitle = MediaController.searchKey(title)
        let wantedArtist = MediaController.searchKey(artist)
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = object["results"] as? [[String: Any]] else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            // 只接受歌名对得上的结果（歌手能对上更好），宁可没有封面也不配错图。
            let matched = results.first { result in
                guard let name = result["trackName"] as? String,
                      MediaController.searchKey(name) == wantedTitle else { return false }
                guard !wantedArtist.isEmpty else { return true }
                let foundArtist = MediaController.searchKey(result["artistName"] as? String ?? "")
                return !foundArtist.isEmpty
                    && (foundArtist.contains(wantedArtist) || wantedArtist.contains(foundArtist))
            }
            guard let result = matched,
                  let raw = (result["artworkUrl600"] as? String)
                    ?? (result["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100bb", with: "600x600bb"),
                  let artwork = URL(string: raw) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            DispatchQueue.main.async { completion(artwork) }
        }.resume()
    }

    /// 搜索匹配用的归一化：忽略大小写、全半角、重音和标点空格。
    nonisolated static func searchKey(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    func downloadArtwork(_ url: URL, key: String, fallback: (() -> Void)? = nil) {
        artworkTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else {
                DispatchQueue.main.async {
                    guard let self, self.artworkKey == key else { return }
                    fallback?()
                }
                return
            }
            DispatchQueue.main.async {
                guard let self, self.artworkKey == key else { return }
                self.nowPlaying.artwork = image
                self.nowPlaying.artworkIsPlaceholder = false
                self.updateAccent(image)
            }
        }
        artworkTask?.resume()
    }
}
