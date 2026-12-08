import AppKit
import Combine
import Foundation

@MainActor
extension MediaController {
    // MARK: - B站

    func startBiliPolling() {
        guard active, currentSourceID == BiliRemote.bundleID, biliTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { MediaController.shared.refreshBili() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        biliTimer = timer
    }

    func stopBiliPolling() {
        biliTimer?.invalidate()
        biliTimer = nil
    }

    func refreshBili() {
        guard currentSourceID == BiliRemote.bundleID else { return }
        // B站自己的 AX 时间在暂停后可能还会短暂走动，单靠位移判断会把暂停误判成播放。
        // 系统 Now Playing 的 isPlaying 更可靠，也让暂停后按钮能马上变成播放三角。
        MediaRemoteHelper.shared.startIfNeeded()
        let helperPlaying: Bool? = {
            guard let latest = MediaRemoteHelper.shared.latest,
                  latest.display == BiliRemote.bundleID
            else { return nil }
            return latest.isPlaying
        }()
        guard let snapshot = BiliRemote.shared.snapshot() else {
            if let helperPlaying, nowPlaying.rate != (helperPlaying ? 1 : 0) {
                nowPlaying.rate = helperPlaying ? 1 : 0
                baseElapsed = nowPlaying.elapsed
                baseStamp = Date()
            }
            return
        }
        let now = Date()
        var next = nowPlaying
        next.duration = snapshot.duration
        next.elapsed = snapshot.elapsed
        if let helperPlaying {
            next.rate = helperPlaying ? 1 : 0
        } else if let last = lastBiliElapsed, let stamp = lastBiliStamp {
            // 助手还没起来时退回位移判断；跳转会产生大跳变，不参与判断。
            let interval = now.timeIntervalSince(stamp)
            let delta = snapshot.elapsed - last
            if interval > 0.4, abs(delta) < 5 {
                next.rate = delta > 0.15 ? 1 : 0
            }
        } else {
            next.rate = 1
        }
        lastBiliElapsed = snapshot.elapsed
        lastBiliStamp = now
        if next.duration != nowPlaying.duration || abs(next.elapsed - nowPlaying.elapsed) > 0.4
            || next.rate != nowPlaying.rate {
            nowPlaying = next
            baseElapsed = snapshot.elapsed
            baseStamp = now
        }
    }
}
