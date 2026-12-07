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
        guard currentSourceID == BiliRemote.bundleID, let snapshot = BiliRemote.shared.snapshot() else { return }
        let now = Date()
        var next = nowPlaying
        next.duration = snapshot.duration
        next.elapsed = snapshot.elapsed
        // 用两次采样的位移判断播放/暂停；跳转会产生大跳变，不参与判断。
        if let last = lastBiliElapsed, let stamp = lastBiliStamp {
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
