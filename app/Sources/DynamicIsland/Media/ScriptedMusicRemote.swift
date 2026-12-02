import AppKit
import Foundation

/// 一次脚本化音乐（Apple Music / Spotify）的播放快照。
struct ScriptedTrack: Equatable {
    enum Kind: String {
        case appleMusic
        case spotify
    }

    let kind: Kind
    let bundleID: String
    var title = ""
    var artist = ""
    var album = ""
    var duration: Double = 0
    var elapsed: Double = 0
    var playing = false
    var artworkURL: URL?

    var hasTrack: Bool { !title.isEmpty && duration > 0.5 }
}

/// 通过 AppleScript 读 Apple Music / Spotify 的当前曲目，并发送播放控制。
/// 不依赖 MediaRemote：这台机器上第三方 Now Playing 元数据读不到。
final class ScriptedMusicRemote {
    static let appleMusic = ScriptedMusicRemote(kind: .appleMusic)
    static let spotify = ScriptedMusicRemote(kind: .spotify)

    let kind: ScriptedTrack.Kind
    private let queue: DispatchQueue

    private init(kind: ScriptedTrack.Kind) {
        self.kind = kind
        self.queue = DispatchQueue(label: "local.dsh.dynamicisland.scripted.\(kind.rawValue)")
    }

    var bundleID: String {
        switch kind {
        case .appleMusic: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        }
    }

    var appName: String {
        switch kind {
        case .appleMusic: return "Music"
        case .spotify: return "Spotify"
        }
    }

    var displayName: String {
        switch kind {
        case .appleMusic: return "Apple Music"
        case .spotify: return "Spotify"
        }
    }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// 读取当前曲目；停止或没有曲目时回调 nil。
    func snapshot(completion: @escaping (ScriptedTrack?) -> Void) {
        guard isRunning else {
            completion(nil)
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            let text = self.run(self.snapshotScript)
            let track = text.flatMap { self.parse($0) }
            DispatchQueue.main.async { completion(track) }
        }
    }

    func toggle() {
        runControl("playpause")
    }

    func next() {
        runControl("next track")
    }

    func previous() {
        runControl("previous track")
    }

    func seek(to seconds: Double) {
        let value = max(0, seconds)
        runControl("set player position to \(String(format: "%.3f", value))")
    }

    // MARK: - AppleScript

    private var snapshotScript: NSAppleScript? {
        NSAppleScript(source: snapshotSource)
    }

    private var snapshotSource: String {
        switch kind {
        case .appleMusic:
            return """
            tell application "Music"
              try
                set s to player state as text
                if s is "stopped" then return "stopped"
                set t to current track
                set d to (ASCII character 31)
                return s & d & (name of t) & d & (artist of t) & d & (album of t) & d & ((duration of t) as text) & d & ((player position) as text)
              on error
                return "stopped"
              end try
            end tell
            """
        case .spotify:
            return """
            tell application "Spotify"
              try
                set s to player state as text
                if s is "stopped" then return "stopped"
                set t to current track
                set d to (ASCII character 31)
                return s & d & (name of t) & d & (artist of t) & d & (album of t) & d & ((duration of t) as text) & d & ((player position) as text) & d & (artwork url of t)
              on error
                return "stopped"
              end try
            end tell
            """
        }
    }

    private func parse(_ text: String) -> ScriptedTrack? {
        let parts = text.components(separatedBy: "\u{1F}")
        guard parts.count >= 6 else { return nil }
        let state = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard state == "playing" || state == "paused" else { return nil }

        var track = ScriptedTrack(kind: kind, bundleID: bundleID)
        track.playing = state == "playing"
        track.title = parts[1]
        track.artist = parts[2]
        track.album = parts[3]
        track.duration = Double(parts[4]) ?? 0
        track.elapsed = Double(parts[5]) ?? 0
        if kind == .spotify {
            // Spotify 的 duration 是毫秒。
            if track.duration > 10_000 { track.duration /= 1000 }
            if parts.count >= 7 {
                let raw = parts[6].trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty { track.artworkURL = URL(string: raw) }
            }
        }
        guard track.hasTrack else { return nil }
        return track
    }

    private func runControl(_ command: String) {
        guard isRunning else { return }
        let source = "tell application \"\(appName)\" to \(command)"
        queue.async { [weak self] in
            guard let self else { return }
            _ = self.run(NSAppleScript(source: source))
        }
    }

    private func run(_ script: NSAppleScript?) -> String? {
        guard let script else { return nil }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            DebugLog.line("scripted \(kind.rawValue) error \(error)")
            return nil
        }
        return result.stringValue
    }
}
