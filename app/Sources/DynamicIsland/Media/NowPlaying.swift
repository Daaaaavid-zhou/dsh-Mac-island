import AppKit

/// 一次「正在播放」快照。
struct NowPlaying: Equatable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var duration: Double = 0
    var elapsed: Double = 0
    var rate: Double = 0
    var artwork: NSImage?
    /// MediaRemote 偶尔会给原始封面数据；留着给第三方播放器兜底，不必反复下载。
    var artworkData: Data?
    /// 当前 artwork 只是应用图标而非专辑封面。真实封面未到达时，玻璃主色也从这张图标里提取。
    var artworkIsPlaceholder: Bool = false
    /// 外部音源的应用名（网易云留空）。非空表示只检测到"这个应用在出声"，没有曲目信息。
    var appName: String = ""
    /// 网易云页面 data-log 里读到的歌曲 ID；网易云播放时优先用它直取歌词。
    var neteaseSongID: Int64 = 0

    /// 网易云等 CEF 应用会把来源写进客户端信息，暂时按标题/歌手判断。
    var isPlaying: Bool { rate > 0.01 }
    var hasTrack: Bool { !title.isEmpty }
    /// 只有应用级信息、拿不到曲目，也就没有歌词可显示。
    var isExternal: Bool { !appName.isEmpty }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(elapsed / duration, 0), 1)
    }

    static func == (lhs: NowPlaying, rhs: NowPlaying) -> Bool {
        lhs.title == rhs.title
            && lhs.artist == rhs.artist
            && lhs.album == rhs.album
            && lhs.duration == rhs.duration
            && lhs.rate == rhs.rate
            && lhs.artwork === rhs.artwork
            && lhs.appName == rhs.appName
            && lhs.neteaseSongID == rhs.neteaseSongID
    }

    static func parse(_ raw: [String: Any]) -> NowPlaying {
        var np = NowPlaying()
        np.title = raw["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? ""
        np.artist = raw["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? ""
        np.album = raw["kMRMediaRemoteNowPlayingInfoAlbum"] as? String ?? ""
        if let d = raw["kMRMediaRemoteNowPlayingInfoDuration"] as? Double { np.duration = d }
        if let e = raw["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? Double { np.elapsed = e }
        if let r = raw["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Double { np.rate = r }
        if let data = raw["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data, !data.isEmpty {
            np.artworkData = data
            np.artwork = NSImage(data: data)
        }
        // 部分播放器只给 timestamp，用于校准已播时长
        if let ts = raw["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date, np.rate > 0 {
            let drift = Date().timeIntervalSince(ts)
            if drift > 0 && drift < 3600 { np.elapsed += drift * np.rate }
        }
        return np
    }
}
