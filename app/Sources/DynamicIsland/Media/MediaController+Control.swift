import AppKit
import Combine
import Foundation

@MainActor
extension MediaController {
    // MARK: - 控制

    func togglePlayPause() {
        if let remote = activeScriptedRemote {
            remote.toggle()
            nowPlaying.rate = nowPlaying.rate > 0 ? 0 : 1
            baseElapsed = nowPlaying.elapsed
            baseStamp = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.pollScripted() }
            return
        }
        if currentSourceID == BiliRemote.bundleID {
            guard BiliRemote.shared.toggle() else {
                DebugLog.line("bili toggle failed")
                return
            }
            nowPlaying.rate = nowPlaying.rate > 0 ? 0 : 1
            baseElapsed = nowPlaying.elapsed
            baseStamp = Date()
            lastBiliElapsed = nowPlaying.elapsed
            lastBiliStamp = Date()
            return
        }
        if usingNetease {
            let expectedPlaying = nowPlaying.rate <= 0
            if expectedPlaying {
                neteaseClickElapsed = max(netease.state.elapsed, nowPlaying.elapsed)
                neteaseAwaitStartAt = Date()
                neteaseAwaitingStart = true
            } else {
                neteaseAwaitingStart = false
            }
            baseElapsed = nowPlaying.elapsed
            baseStamp = Date()
            netease.togglePlayPause()
            nowPlaying.rate = expectedPlaying ? 1 : 0
            verifyNeteaseToggle(expectedPlaying: expectedPlaying)
            return
        }
        bridge.send(.togglePlayPause)
        nowPlaying.rate = nowPlaying.rate > 0 ? 0 : 1
        baseStamp = Date()
        scheduleRefresh()
    }

    /// 网易云按钮是异步点击：CDP 断连或页面重挂载时可能丢一次，UI 却已经翻成相反状态，
    /// 于是出现「显示在播、其实没声音」。三秒后核对一次，真的丢了就补发一次；
    /// 还失败就把 UI 拉回实际状态，避免一直骗用户。
    func verifyNeteaseToggle(expectedPlaying: Bool) {
        neteaseToggleToken += 1
        let token = neteaseToggleToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self, token == self.neteaseToggleToken, self.usingNetease else { return }
            guard self.netease.state.playing != expectedPlaying else { return }
            // 状态字段偶尔比按钮慢半拍；进度已经在走就说明播放其实生效了，
            // 此时再补点一次会把刚播的曲子重新按停。
            let progressed = abs(self.netease.state.elapsed - self.neteaseClickElapsed) > 0.25
            if expectedPlaying, progressed {
                DebugLog.line("netease progress moved; treat as playing")
                self.neteaseAwaitingStart = false
                self.nowPlaying.rate = 1
                self.baseElapsed = self.netease.state.elapsed
                self.baseStamp = Date()
                return
            }
            if !expectedPlaying, !progressed {
                DebugLog.line("netease progress stopped; treat as paused")
                self.neteaseAwaitingStart = false
                self.nowPlaying.rate = 0
                self.baseElapsed = self.netease.state.elapsed
                self.baseStamp = Date()
                return
            }
            DebugLog.line("netease toggle lost; retry expected=\(expectedPlaying)")
            self.baseElapsed = self.nowPlaying.elapsed
            self.baseStamp = Date()
            self.neteaseClickElapsed = self.netease.state.elapsed
            self.netease.togglePlayPause()
            self.nowPlaying.rate = expectedPlaying ? 1 : 0
            if expectedPlaying { self.neteaseAwaitStartAt = Date() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self, token == self.neteaseToggleToken else { return }
                guard self.netease.state.playing != expectedPlaying else { return }
                DebugLog.line("netease toggle still mismatched; sync UI to actual")
                self.neteaseAwaitingStart = false
                self.nowPlaying.rate = self.netease.state.playing ? 1 : 0
                self.baseElapsed = self.nowPlaying.elapsed
                self.baseStamp = Date()
            }
        }
    }

    func next() {
        if let remote = activeScriptedRemote {
            remote.next()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.pollScripted() }
            return
        }
        if usingNetease { netease.next(); return }
        bridge.send(.nextTrack)
        scheduleRefresh(delay: 0.5)
    }

    func previous() {
        if let remote = activeScriptedRemote {
            remote.previous()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.pollScripted() }
            return
        }
        if usingNetease { netease.previous(); return }
        bridge.send(.previousTrack)
        scheduleRefresh(delay: 0.5)
    }

    var activeScriptedRemote: ScriptedRemoteControlling? {
        if currentSourceID == appleMusic.bundleID { return appleMusic }
        if currentSourceID == spotify.bundleID { return spotify }
        if MediaRemoteMusicRemote.supportedBundleIDs.contains(currentSourceID) {
            return MediaRemoteMusicRemote.shared
        }
        return nil
    }

    func seek(to seconds: Double) {
        if let remote = activeScriptedRemote {
            let target = nowPlaying.duration > 0 ? min(max(0, seconds), nowPlaying.duration) : max(0, seconds)
            nowPlaying.elapsed = target
            baseElapsed = target
            baseStamp = Date()
            remote.seek(to: target)
            return
        }
        if nowPlaying.isExternal { return }
        nowPlaying.elapsed = seconds
        baseElapsed = seconds
        baseStamp = Date()
        if usingNetease {
            // 网易云进度条 1 秒后才回传新位置；这段时间先信本地目标，不然歌词会先跳回旧位置。
            lastNeteaseSeekAt = Date()
            netease.seek(to: seconds)
            return
        }
        bridge.seek(to: seconds)
    }

    func scheduleRefresh(delay: TimeInterval = 0.2) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
}
}
