import AppKit
import Foundation

/// 通过系统 Now Playing（MediaRemote）读 QQ音乐 / 酷狗的曲目信息。
/// 这两家都实现了 MPNowPlayingInfoCenter，歌名、歌手、时长、进度和封面
/// 由系统统一提供；播放控制也走 MediaRemote，不需要 UI 脚本。
final class MediaRemoteMusicRemote: ScriptedRemoteControlling {
    static let shared = MediaRemoteMusicRemote()

    static let supportedBundleIDs: Set<String> = [
        "com.tencent.QQMusicMac",
        "com.kugou.mac.Music"
    ]

    private let helper = MediaRemoteHelper.shared
    private var lastRestart = Date.distantPast

    private init() {}

    var isRunning: Bool {
        Self.supportedBundleIDs.contains { bundleID in
            Self.isRunningApp(bundleID)
        }
    }

    /// 读取当前 Now Playing 的曲目；当前应用不属于三家音乐客户端时返回 nil。
    /// 返回 nil 不等于播放器没开：暂停且系统不再提供元数据时，
    /// MediaController 会用上一首的 scriptedHold 保住暂停画面。
    func snapshot(completion: @escaping (ScriptedTrack?) -> Void) {
        guard isRunning else {
            completion(nil)
            return
        }
        helper.startIfNeeded()
        // 助手进程活着但长时间没有输出时，系统回调多半已经挂住；
        // 重启一次比一直退化成「外部音源」更可靠，15 秒内最多重启一次。
        if helper.needsRestart, Date().timeIntervalSince(lastRestart) > 15 {
            lastRestart = Date()
            helper.restart()
            completion(nil)
            return
        }
        guard let snapshot = helper.latest, snapshot.hasTrack else {
            completion(nil)
            return
        }

        var bundleID = snapshot.display
        if !Self.supportedBundleIDs.contains(bundleID) {
            bundleID = NSRunningApplication(processIdentifier: snapshot.pid)?.bundleIdentifier ?? ""
        }
        guard Self.supportedBundleIDs.contains(bundleID), Self.isRunningApp(bundleID) else {
            completion(nil)
            return
        }

        let track = ScriptedTrack(
            kind: .mediaRemote,
            bundleID: bundleID,
            title: snapshot.title,
            artist: snapshot.artist,
            album: snapshot.album,
            duration: snapshot.duration,
            elapsed: snapshot.elapsed,
            playing: snapshot.isPlaying,
            artworkURL: nil,
            artworkData: snapshot.artworkData
        )
        completion(track)
    }

    func toggle() {
        helper.startIfNeeded()
        helper.send("toggle")
    }

    func next() {
        helper.startIfNeeded()
        helper.send("next")
    }

    func previous() {
        helper.startIfNeeded()
        helper.send("previous")
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        helper.startIfNeeded()
        helper.send(String(format: "seek %.3f", max(0, seconds)))
    }

    private static func isRunningApp(_ bundleID: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { !$0.isTerminated }
    }
}

extension ScriptedMusicRemote: ScriptedRemoteControlling {}
