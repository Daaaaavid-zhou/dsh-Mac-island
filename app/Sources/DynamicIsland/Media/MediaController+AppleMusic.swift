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

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            self.scriptedPolling = false
            self.acceptScripted()
        }
    }

    /// 脚本源暂停时把最后一首留给 applyPriority；播放器还在运行就显示暂停态。
    func acceptScripted() {
        let playing = [latestAppleMusic, latestSpotify]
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
        return [latestAppleMusic, latestSpotify]
            .compactMap { $0 }
            .first { $0.hasTrack && !$0.playing && isRunningMediaPlayer($0.bundleID) }
    }

    /// 当前脚本源的最新快照；用来判断某个正在出声的应用是不是已经暂停的脚本源。
    func scriptedTrack(for bundleID: String) -> ScriptedTrack? {
        if bundleID == appleMusic.bundleID { return latestAppleMusic }
        if bundleID == spotify.bundleID { return latestSpotify }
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
            next.elapsed = track.elapsed
            next.rate = track.playing ? 1 : 0
            if next.duration != nowPlaying.duration
                || abs(next.elapsed - nowPlaying.elapsed) > 0.4
                || next.rate != nowPlaying.rate {
                nowPlaying = next
                baseElapsed = track.elapsed
                baseStamp = Date()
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
        if next.artwork == nil,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.bundleID) {
            next.artwork = NSWorkspace.shared.icon(forFile: appURL.path)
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
        if let url = track.artworkURL {
            downloadArtwork(url, key: key)
            return
        }
        guard track.kind == .appleMusic else { return }
        // 先用 Music.app 自己保存的封面（本地文件和流媒体曲目都有原图），
        // 拿不到时才退回 iTunes 商店，并且必须歌名对得上，避免配错同名歌曲的封面。
        appleMusic.artwork { [weak self] image in
            guard let self, self.artworkKey == key else { return }
            if let image {
                self.nowPlaying.artwork = image
                self.updateAccent(image)
                return
            }
            self.iTunesArtworkURL(title: track.title, artist: track.artist) { [weak self] url in
                guard let self, let url else { return }
                self.downloadArtwork(url, key: key)
            }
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

    func downloadArtwork(_ url: URL, key: String) {
        artworkTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.artworkKey == key else { return }
                self.nowPlaying.artwork = image
                self.updateAccent(image)
            }
        }
        artworkTask?.resume()
    }
}
