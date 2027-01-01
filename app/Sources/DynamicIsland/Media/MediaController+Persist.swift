import AppKit
import Combine
import Foundation

@MainActor
extension MediaController {
    // MARK: - 数据落地

    /// 数据源选择：手动选过的源优先；其次谁在出声用谁；都安静时保留暂停画面，播放器退出后才清空。
    func recompute() {
        applyPriority()
        rebuildSources()
    }

    func applyPriority() {
        // 连接短暂抖动时仍保留上一首，NeteaseBridge 会在 5 秒后清空状态。
        let state = latestNetease
        let activity = latestActivity

        if let preferredID {
            if preferredID == "netease" {
                // 手动选过网易云：正在播放，或播放器还开着但已暂停，都留在岛上
                if let state, state.hasTrack, state.playing {
                    applyNetease(state)
                    return
                }
                // 手动点网易云时，即使 B站/别的源还在出声，也应切到网易云的歌曲；
                // 之前要求 activity == nil，B站暂停但音频活动还在时点了会没反应。
                if let state, state.hasTrack,
                   isRunningMediaPlayer("com.netease.163music") {
                    applyNetease(state)
                    return
                }
                self.preferredID = nil
            } else {
                if let activity, activity.bundleID == preferredID,
                   activityIsPlaying(activity) {
                    applyActivity(activity)
                    return
                }
                if let track = scriptedTrack(for: preferredID), track.hasTrack, track.playing,
                   isRunningMediaPlayer(preferredID) {
                    applyScripted(track)
                    return
                }
                if preferredID == currentSourceID, nowPlaying.hasTrack,
                   isRunningMediaPlayer(preferredID) {
                    if keepPausedSnapshot() { return }
                }
                if AudioActivity.shared.recent.contains(where: { $0.bundleID == preferredID }) {
                    applyPreferredPlaceholder(preferredID)
                    return
                }
                self.preferredID = nil
            }
        }

        let now = Date()
        notePlayback("netease", playing: state?.hasTrack == true && state?.playing == true, at: now)
        for track in [latestAppleMusic, latestSpotify, latestThirdParty, scriptedHold] {
            guard let track else { continue }
            notePlayback(track.bundleID, playing: track.hasTrack && track.playing, at: now)
        }
        if let biliPlaying = currentBiliPlaying() {
            notePlayback(BiliRemote.bundleID, playing: biliPlaying, at: now)
        }

        // 谁在出声就用谁；多个源同时出声时，用最后开始播放的那个。
        if let audibleID = mostRecentAudibleSource() {
            if audibleID == "netease", let state {
                applyNetease(state)
                return
            }
            if audibleID == BiliRemote.bundleID,
               let activity, activity.bundleID == audibleID {
                applyActivity(activity)
                return
            }
            let track = scriptedTrack(for: audibleID)
                ?? (scriptedHold?.bundleID == audibleID ? scriptedHold : nil)
            if let track, track.hasTrack, track.playing {
                applyScripted(track)
                return
            }
            if let activity, activity.bundleID == audibleID {
                applyActivity(activity)
                return
            }
        }

        // 没有任何声音时不再直接清空：播放器还开着就保留最后一帧暂停态。
        // 只有所有媒体播放器都退出了，才回到「暂未播放 / 播放源」空态。
        if applyPausedFallback() { return }
        clearNowPlaying()
    }

    /// 记录一个源开始/停止播放，供「同时播放时最后开始者优先」排序。
    func notePlayback(_ id: String, playing: Bool, at now: Date) {
        let wasPlaying = sourceWasPlaying[id] ?? false
        if playing {
            if !wasPlaying || sourceStartedAt[id] == nil {
                sourceStartedAt[id] = now
            }
        } else {
            sourceStartedAt[id] = nil
        }
        sourceWasPlaying[id] = playing
    }

    /// B站是否真的在出声：优先信 MediaRemote 的权威状态，取不到时退回岛内状态。
    func currentBiliPlaying() -> Bool? {
        let id = BiliRemote.bundleID
        guard isRunningMediaPlayer(id) else { return nil }
        MediaRemoteHelper.shared.startIfNeeded()
        let latest = MediaRemoteHelper.shared.latest
        if let latest, latest.display == id {
            return latest.isPlaying
        }
        if latestActivity?.bundleID == id {
            if currentSourceID == id, nowPlaying.hasTrack {
                return nowPlaying.rate > 0.01
            }
            // helper 已有数据但 Now Playing 是别的应用：B站不是当前出声源，
            // 不能只凭 CoreAudio 的残留活动判为在播，否则会挡住真正在播的源。
            return latest == nil
        }
        return nil
    }

    func isScriptedSource(_ bundleID: String) -> Bool {
        bundleID == appleMusic.bundleID || bundleID == spotify.bundleID
            || MediaRemoteMusicRemote.supportedBundleIDs.contains(bundleID)
    }

    func activityIsPlaying(_ activity: AudioActivity.Source) -> Bool {
        if activity.bundleID == BiliRemote.bundleID {
            return currentBiliPlaying() ?? true
        }
        if let track = scriptedTrack(for: activity.bundleID) {
            return track.playing
        }
        return true
    }

    /// 所有正在出声的候选源，按开始播放时间选最后一个。
    func mostRecentAudibleSource() -> String? {
        var candidates: [String: Date] = [:]
        func consider(_ id: String, at time: Date) {
            if let old = candidates[id], old > time { return }
            candidates[id] = time
        }

        if let state = latestNetease, state.hasTrack, state.playing,
           let at = sourceStartedAt["netease"] {
            consider("netease", at: at)
        }
        for track in [latestAppleMusic, latestSpotify, latestThirdParty, scriptedHold] {
            guard let track, track.hasTrack, track.playing,
                  isRunningMediaPlayer(track.bundleID),
                  let at = sourceStartedAt[track.bundleID] else { continue }
            consider(track.bundleID, at: at)
        }
        if let at = sourceStartedAt[BiliRemote.bundleID], currentBiliPlaying() == true {
            consider(BiliRemote.bundleID, at: at)
        }
        if let activity = latestActivity {
            let id = activity.bundleID
            if id != BiliRemote.bundleID, !isScriptedSource(id) {
                consider(id, at: AudioActivity.shared.currentStartedAt ?? Date())
            }
        }
        return candidates.max(by: { $0.value < $1.value })?.key
    }

    /// 暂停兜底：当前源还在运行就保留它，否则找仍在运行的网易云 / 脚本播放器。
    func applyPausedFallback() -> Bool {
        if currentSourceID == "netease",
           let state = latestNetease, state.hasTrack,
           isRunningMediaPlayer("com.netease.163music") {
            applyNetease(state)
            return true
        }
        if let track = scriptedTrack(for: currentSourceID),
           track.hasTrack, isRunningMediaPlayer(track.bundleID) {
            applyScripted(track)
            return true
        }
        if !currentSourceID.isEmpty, nowPlaying.hasTrack, isRunningMediaPlayer(currentSourceID) {
            return keepPausedSnapshot()
        }
        if let state = latestNetease, state.hasTrack,
           isRunningMediaPlayer("com.netease.163music") {
            applyNetease(state)
            return true
        }
        if let track = pausedScriptedTrack() {
            applyScripted(track)
            return true
        }
        return false
    }

    /// 保留上一帧的画面，只把播放状态改成暂停；B站顺便补一次时长。
    @discardableResult
    func keepPausedSnapshot() -> Bool {
        guard nowPlaying.hasTrack else { return false }
        var paused = nowPlaying
        paused.rate = 0
        if currentSourceID == BiliRemote.bundleID, let snapshot = BiliRemote.shared.snapshot() {
            paused.duration = snapshot.duration
            paused.elapsed = snapshot.elapsed
        }
        usingNetease = false
        usingScripted = false
        baseElapsed = paused.elapsed
        baseStamp = Date()
        if currentSourceID == BiliRemote.bundleID {
            lastBiliElapsed = paused.elapsed
            lastBiliStamp = Date()
            if active { startBiliPolling() }
        }
        nowPlaying = paused
        return true
    }

    /// 暂停后是否还认为这个应用是「媒体播放器」。只认专门的客户端，不认浏览器。
    func isRunningMediaPlayer(_ bundleID: String) -> Bool {
        let id = bundleID == "netease"
            ? "com.netease.163music"
            : AudioActivity.normalizedBundleID(bundleID)
        guard Self.mediaPlayerBundles.contains(id) else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { !$0.isTerminated }
    }

    /// 所有音源都安静了：把岛上内容清空（「只要有声音就显示，没声音就消失」）。
    func clearNowPlaying() {
        placeholderWork?.cancel()
        placeholderWork = nil
        preferredID = nil
        scriptedHold = nil
        usingScripted = false
        artworkKey = ""
        artworkTask?.cancel()
        stopBiliPolling()
        lastBiliElapsed = nil
        lastBiliStamp = nil
        resetAccent()
        guard nowPlaying.hasTrack || usingNetease else { return }
        usingNetease = false
        currentSourceID = ""
        baseElapsed = 0
        nowPlaying = NowPlaying()
    }

    /// 选中的外部应用此刻没有音频输出：只在岛内给一个「已切换」的占位，
    /// 不激活、不打开桌面窗口；等它真的出声后再换成实际内容。
    func applyPreferredPlaceholder(_ bundleID: String) {
        guard let entry = AudioActivity.shared.recent.first(where: { $0.bundleID == bundleID }),
              !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
            preferredID = nil
            return
        }
        // 这个应用一直没出声的话，6 秒后按「没声音就消失」撤掉占位
        schedulePlaceholderExpiry(bundleID)
        var next = NowPlaying()
        next.title = entry.name
        next.artist = "已切换 · 播放后显示内容"
        next.appName = entry.name
        next.artwork = AudioActivity.shared.icon(forBundleID: bundleID)
        next.rate = 0
        usingNetease = false
        baseElapsed = 0
        baseStamp = Date()
        currentSourceID = bundleID
        next.artworkIsPlaceholder = true
        nowPlaying = next
        updateAccent(next.artwork)
    }

    /// 手动选中的源 6 秒内一直没有声音输出，就当没声音处理，把这个选择撤掉。
    func schedulePlaceholderExpiry(_ bundleID: String) {
        placeholderWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.preferredID == bundleID else { return }
                self.preferredID = nil
                self.recompute()
            }
        }
        placeholderWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    /// 播放源列表：网易云在最前，其余按最近使用排序，最多四个。
    func rebuildSources() {
        var list: [PlaybackSource] = []
        var seen = Set<String>()
        let current = AudioActivity.normalizedBundleID(currentSourceID)

        // 注意：@Published 在 willSet 阶段发通知，sink 里读 netease.state 拿到的还是旧值，
        // 所以这里必须用订阅缓存下来的 latestNetease。
        if let latest = latestNetease, latest.hasTrack, latest.playing {
            seen.insert("netease")
            list.append(PlaybackSource(
                id: "netease",
                name: "网易云音乐",
                icon: AudioActivity.shared.icon(forBundleID: "com.netease.163music"),
                isCurrent: currentSourceID == "netease"
            ))
        }
        // 网易云开着但暂停 / 还没选歌时也要出现在播放源里，点一下只切到岛内显示。
        if isRunningMediaPlayer("netease"), seen.insert("netease").inserted {
            list.append(PlaybackSource(
                id: "netease",
                name: "网易云音乐",
                icon: AudioActivity.shared.icon(forBundleID: "com.netease.163music"),
                isCurrent: currentSourceID == "netease"
            ))
        }
        if let activity = latestActivity {
            let id = AudioActivity.normalizedBundleID(activity.bundleID)
            if seen.insert(id).inserted {
                list.append(PlaybackSource(
                    id: id,
                    name: activity.name,
                    icon: activity.icon ?? AudioActivity.shared.icon(forBundleID: id),
                    isCurrent: current == id
                ))
            }
        }
        // 已经打开、但还没出声的播放器也要出现在列表里：B站、音乐等应用开着
        // 就能在空态直接点它，不用先播一遍让它进入 recent。
        for bundleID in Self.mediaPlayerOrder {
            guard bundleID != NeteaseBridge.bundleID,
                  isRunningMediaPlayer(bundleID) else { continue }
            let id = AudioActivity.normalizedBundleID(bundleID)
            guard seen.insert(id).inserted else { continue }
            let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first?.localizedName ?? id
            list.append(PlaybackSource(
                id: id,
                name: name,
                icon: AudioActivity.shared.icon(forBundleID: id),
                isCurrent: current == id
            ))
        }
        for known in AudioActivity.shared.recent {
            // 旧的 UserDefaults 里可能同时有宿主和 Helper；这里再按宿主 id 去一次重。
            let id = AudioActivity.normalizedBundleID(known.bundleID)
            guard seen.insert(id).inserted else { continue }
            list.append(PlaybackSource(
                id: id,
                name: known.name,
                icon: AudioActivity.shared.icon(forBundleID: id),
                isCurrent: current == id
            ))
        }
        if sources != list { sources = list }
    }

    /// 点播放源图标只切岛内显示，不激活、也不启动桌面应用；
    /// 用户真正在播放器里点播放时，才由系统把窗口带到桌面。
    func selectSource(_ id: String) {
        guard id != currentSourceID else { return }
        preferredID = id
        recompute()
    }

    /// 外部来源：有窗口标题就显示标题（视频名 / 网页标题），否则退回应用名。
    /// B站额外从辅助功能树里补上进度和总时长，这样岛上才有可拖的进度条。
    func applyActivity(_ source: AudioActivity.Source) {
        placeholderWork?.cancel()
        placeholderWork = nil
        let appName = source.name
        let contentTitle = (source.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = contentTitle.isEmpty ? appName : contentTitle
        let artist = contentTitle.isEmpty ? "正在播放声音" : appName
        let isBili = source.bundleID == BiliRemote.bundleID
        usingScripted = false
        if !isBili { stopBiliPolling() }
        let snapshot = isBili ? BiliRemote.shared.snapshot() : nil
        let hasAudio = latestActivity?.bundleID == source.bundleID
        let sameContent = !usingNetease && nowPlaying.appName == appName && nowPlaying.title == title
            && nowPlaying.artwork != nil

        // 同一个 B站视频：保留播放/暂停状态，只把 AX 读到的时间写进去。
        // B站暂停后系统音频活动可能还会短暂保留，不能因为 hasAudio 就把 rate 又改回 1；
        // 同一个视频的播放/暂停交给 refreshBili 的位移判断，这里只更新 AX 时间。
        if sameContent, nowPlaying.rate > 0 || isBili {
            if isBili, let snapshot {
                var next = nowPlaying
                next.duration = snapshot.duration
                next.elapsed = snapshot.elapsed
                if !hasAudio { next.rate = 0 }
                nowPlaying = next
                baseElapsed = snapshot.elapsed
                baseStamp = Date()
                lastBiliElapsed = snapshot.elapsed
                lastBiliStamp = Date()
                if active { startBiliPolling() }
            }
            return
        }

        var next = NowPlaying()
        next.title = title
        next.artist = artist
        next.appName = appName
        next.artwork = source.icon
        next.artworkIsPlaceholder = true
        next.duration = snapshot?.duration ?? 0
        next.elapsed = snapshot?.elapsed ?? 0
        next.rate = hasAudio ? 1 : (isBili ? 0 : 1)
        usingNetease = false
        currentSourceID = source.bundleID
        baseElapsed = next.elapsed
        baseStamp = Date()
        if isBili, let snapshot {
            lastBiliElapsed = snapshot.elapsed
            lastBiliStamp = Date()
        }
        nowPlaying = next
        updateAccent(source.icon)
        if isBili, active { startBiliPolling() }
    }

    func applyNetease(_ state: NeteaseState) {
        guard state.hasTrack else {
            if usingNetease {
                usingNetease = false
                neteaseAwaitingStart = false
                baseElapsed = 0
                nowPlaying = NowPlaying()
                resetAccent()
            }
            return
        }
        placeholderWork?.cancel()
        placeholderWork = nil
        let wasUsingNetease = usingNetease
        let wasPlaying = nowPlaying.rate > 0.01
        let isNewTrack = !wasUsingNetease
            || nowPlaying.title != state.title
            || nowPlaying.artist != state.artist
            || abs(nowPlaying.duration - state.duration) > 0.5
            || nowPlaying.neteaseSongID != state.songId
        if isNewTrack { lastNeteaseLyricTime = -1 }
        // 刚点播放时先别让本地时钟起跑：等网易云进度第一次真正前进，
        // 或者等满 3.5 秒（按钮丢了会有一次补点），再按它报的位置继续。
        let wasAwaitingStart = neteaseAwaitingStart
        var awaitingStart = wasAwaitingStart
        if awaitingStart {
            if state.playing, state.elapsed > neteaseClickElapsed + 0.2 {
                awaitingStart = false
                neteaseAwaitingStart = false
                baseElapsed = state.elapsed
                baseStamp = Date()
            } else if Date().timeIntervalSince(neteaseAwaitStartAt) > 3.5 {
                awaitingStart = false
                neteaseAwaitingStart = false
                baseElapsed = state.elapsed
                baseStamp = Date()
            } else {
                // 进度还没走，保持在网易云当前报的位置；图标可以先显示成播放。
                baseElapsed = state.elapsed
                baseStamp = Date()
            }
        }
        if wasAwaitingStart, !awaitingStart {
            DebugLog.line("netease start \(state.elapsed > neteaseClickElapsed + 0.2 ? "confirmed" : "timeout") elapsed=\(String(format: "%.2f", state.elapsed))")
        }
        // 网易云歌词页换行时带当前行的起始时间。用它把本地时钟钉到行首，
        // 比等 0.3 秒一次的进度轮询更准，也不会让延迟逐行累积。
        let lyricAdvanced = !isNewTrack && !awaitingStart && state.lyricTime >= 0
            && state.lyricTime <= state.elapsed + 5
            && abs(state.lyricTime - lastNeteaseLyricTime) > 0.01
        lastNeteaseLyricTime = state.lyricTime
        let localElapsed = (wasUsingNetease && !awaitingStart)
            ? baseElapsed + Date().timeIntervalSince(baseStamp) * nowPlaying.rate
            : state.elapsed
        let seekRecent = lastNeteaseSeekAt.map { Date().timeIntervalSince($0) < 2.0 } ?? false
        // 网易云进度每秒只回传一次，而且同一个值会重复三四次。
        // 播放中绝不能用「状态值比本地慢」来把时钟往回拽，否则歌词会周期性回跳；
        // 只有真正的大幅跳转（用户拖动进度、外部接管）才重新对齐。
        let jumpedBack = state.elapsed < localElapsed - 5.0
        let jumpedForward = state.elapsed > localElapsed + 2.0
        let playbackChanged = state.playing != wasPlaying && !awaitingStart
        let shouldSnap = isNewTrack
            || !wasUsingNetease
            || playbackChanged
            || lyricAdvanced
            || (!seekRecent && (jumpedBack || jumpedForward))
        if shouldSnap {
            if !isNewTrack {
                DebugLog.line("netease snap play=\(state.playing)/\(wasPlaying) back=\(jumpedBack) fwd=\(jumpedForward) state=\(String(format: "%.2f", state.elapsed)) local=\(String(format: "%.2f", localElapsed))")
            }
            baseElapsed = lyricAdvanced ? max(state.elapsed, state.lyricTime) : state.elapsed
            baseStamp = Date()
        }
        usingNetease = true
        usingScripted = false
        stopBiliPolling()
        currentSourceID = "netease"
        var next = nowPlaying
        if isNewTrack { next = NowPlaying() }
        next.title = state.title
        next.artist = state.artist
        next.album = state.album
        next.neteaseSongID = state.songId
        next.duration = state.duration
        let displayElapsed = shouldSnap ? baseElapsed : localElapsed
        next.elapsed = state.duration > 0
            ? min(max(displayElapsed, 0), state.duration)
            : max(displayElapsed, 0)
        next.rate = (state.playing || awaitingStart) ? 1 : 0
        next.artwork = netease.cover
        next.artworkIsPlaceholder = false
        nowPlaying = next
        updateAccent(netease.cover)
    }

    /// 封面换了或者切了播放源，就重新取主色。
    /// 之前只按 NSImage 实例去重：新源没有封面时取色失败会直接 return，音波一直留着
    /// 上一首的颜色；两个源复用同一个应用图标时也不会重算。现在把「源 + 曲目」也编进 key。
    func updateAccent(_ image: NSImage?) {
        let key = currentSourceID + "|" + nowPlaying.appName + "|" + nowPlaying.title + "|" + nowPlaying.artist
        guard key != accentKey || image !== lastAccentSource else { return }
        accentKey = key
        lastAccentSource = image
        // 有真实封面就用封面；没有封面（或封面还在路上）时，用当前媒体源的应用图标取色。
        // 网易云的内置通道只传封面，没有封面时也要补上它自己的应用图标，不能退成默认蓝。
        // 两者都取不到有意义的颜色时回到默认蓝，绝不沿用上一首的主色。
        let tintSource: NSImage?
        if let image {
            tintSource = image
        } else if currentSourceID == "netease" {
            tintSource = AudioActivity.shared.icon(forBundleID: "com.netease.163music")
        } else {
            tintSource = nil
        }
        let color = tintSource.flatMap { MediaController.dominantColor(of: $0) } ?? Self.defaultAccent
        if !accent.isEqual(color) { accent = color }
        // 真实封面优先；暂未拿到封面时，QQ音乐/酷狗/外部媒体等占位 artwork 就是应用图标本身。
        // 玻璃色板同样从这张图标里按像素取主色，后续真实封面到达时再自然切换。
        let nextRecipe = tintSource.flatMap { MediaGlassTint.recipe(from: $0) }
        if glassRecipe != nextRecipe { glassRecipe = nextRecipe }
    }

    /// 没有正在播放的内容时回到默认色，避免空态还留着上一首的主色。
    func resetAccent() {
        accentKey = ""
        lastAccentSource = nil
        if !accent.isEqual(Self.defaultAccent) { accent = Self.defaultAccent }
        if glassRecipe != nil { glassRecipe = nil }
    }

    /// 取封面主色：先按色相聚类，挑出占面积最大的一簇鲜艳颜色，而不是把所有像素
    /// 平均成一块灰。封面本身没有鲜艳色（黑白 / 灰度）时退回整体平均色，音波呈灰白，
    /// 不会沿用上一首的颜色。
    /// 直接缩到 32x32 再采样，避免整张 TIFF 展开（原图 1000px 时峰值会多占好几 MB）。
    static func dominantColor(of image: NSImage) -> NSColor? {
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side,
            bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        let bucketCount = 24
        var hueWeights = [Double](repeating: 0, count: bucketCount)
        var huePixels = [Int](repeating: 0, count: bucketCount)
        var vivid: [(r: Double, g: Double, b: Double, hue: Double, weight: Double)] = []
        vivid.reserveCapacity(side * side)
        var sumR = 0.0, sumG = 0.0, sumB = 0.0, sumWeight = 0.0

        for index in stride(from: 0, to: pixels.count, by: 4) {
            let rr = Double(pixels[index]) / 255
            let gg = Double(pixels[index + 1]) / 255
            let bb = Double(pixels[index + 2]) / 255
            let hi = max(rr, max(gg, bb))
            let lo = min(rr, min(gg, bb))
            // 整张图的平均色只用于黑白封面的兜底，权重按亮度给，避免纯黑背景吃掉颜色。
            let neutralWeight = 0.15 + hi * 0.85
            sumR += rr * neutralWeight
            sumG += gg * neutralWeight
            sumB += bb * neutralWeight
            sumWeight += neutralWeight

            let delta = hi - lo
            let sat = hi <= 0 ? 0 : delta / hi
            guard sat >= 0.14, hi >= 0.12 else { continue }
            var hue: Double
            if hi == rr {
                hue = ((gg - bb) / delta).truncatingRemainder(dividingBy: 6)
            } else if hi == gg {
                hue = (bb - rr) / delta + 2
            } else {
                hue = (rr - gg) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
            let weight = (0.3 + sat) * (0.2 + hi * 0.8)
            let bucket = min(bucketCount - 1, Int(hue * Double(bucketCount)))
            hueWeights[bucket] += weight
            huePixels[bucket] += 1
            vivid.append((rr, gg, bb, hue, weight))
        }

        guard sumWeight > 0 else { return nil }

        // 兜底色：整张图的平均色。灰度 / 黑白封面给一个看得见的浅灰，而不是默认蓝。
        func averageColor() -> NSColor {
            let r = sumR / sumWeight
            let g = sumG / sumWeight
            let b = sumB / sumWeight
            let average = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            // 黑白封面常有轻微的冷暖色偏（扫描、印刷或图片压缩）。色偏很低时
            // 应保持中性，不能把它放大成高饱和的彩色音波。
            guard saturation > 0.18 else {
                return NSColor(calibratedWhite: min(0.92, max(0.62, brightness * 0.95)), alpha: 1)
            }
            return NSColor(
                calibratedHue: hue,
                saturation: min(1, max(saturation * 1.15, 0.55)),
                brightness: min(0.92, max(brightness, 0.72)),
                alpha: 1
            )
        }

        guard !vivid.isEmpty else { return averageColor() }

        // 峰值桶加上左右各一桶，抵消 hue 边界把同一片颜色劈成两半。
        var best = 0
        var bestScore = -1.0
        for index in 0..<bucketCount {
            let prev = hueWeights[(index + bucketCount - 1) % bucketCount]
            let next = hueWeights[(index + 1) % bucketCount]
            let score = hueWeights[index] + (prev + next) * 0.5
            if score > bestScore {
                bestScore = score
                best = index
            }
        }
        let totalWeight = hueWeights.reduce(0, +)
        // 整张图几乎都是灰色、只剩几个彩色噪点时，这一簇不能代表封面。
        guard huePixels[best] >= 12, hueWeights[best] >= totalWeight * 0.06 else {
            return averageColor()
        }

        let center = (Double(best) + 0.5) / Double(bucketCount)
        var clusterR = 0.0, clusterG = 0.0, clusterB = 0.0, clusterWeight = 0.0
        for sample in vivid {
            let distance = abs(sample.hue - center)
            let hueDistance = min(distance, 1 - distance)
            guard hueDistance <= 1.5 / Double(bucketCount) else { continue }
            clusterR += sample.r * sample.weight
            clusterG += sample.g * sample.weight
            clusterB += sample.b * sample.weight
            clusterWeight += sample.weight
        }
        guard clusterWeight > 0 else { return averageColor() }
        let base = NSColor(
            calibratedRed: clusterR / clusterWeight,
            green: clusterG / clusterWeight,
            blue: clusterB / clusterWeight,
            alpha: 1
        )
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        // 聚类时只把 sat≥0.14 的像素纳入候选，灰白封面里的少量冷色反光也会
        // 形成一个“鲜艳簇”。这里再检查簇在提饱和之前的真实彩度：只是带一点
        // 蓝灰色偏的灰度图仍归中性，不用后续的最低饱和兜底把它染成蓝色。
        guard saturation >= 0.24 else {
            return averageColor()
        }
        return NSColor(
            calibratedHue: hue,
            saturation: min(1, max(saturation * 1.2, 0.58)),
            brightness: min(0.93, max(brightness * 1.05, 0.72)),
            alpha: 1
        )
    }

    func refresh() {
        if Demo.enabled { return }
        guard !usingNetease, !usingScripted, !nowPlaying.isExternal else { return }
        bridge.fetchInfo { [weak self] raw in
            Task { @MainActor in
                guard let self else { return }
                let parsed = NowPlaying.parse(raw)
                if parsed.title != self.nowPlaying.title || parsed.artist != self.nowPlaying.artist {
                    self.baseElapsed = parsed.elapsed
                    self.baseStamp = Date()
                }
                if !parsed.hasTrack {
                    self.nowPlaying = parsed
                    self.resetAccent()
                    return
                }
                self.baseElapsed = parsed.elapsed
                self.baseStamp = Date()
                self.nowPlaying = parsed
                self.updateAccent(parsed.artwork)
            }
        }
    }

    func tick() {
        guard active, nowPlaying.hasTrack, nowPlaying.rate > 0.01 else { return }
        // 等网易云真的开始走之前，本地时钟和歌词都保持不动。
        guard !(usingNetease && neteaseAwaitingStart) else { return }
        let elapsed = baseElapsed + Date().timeIntervalSince(baseStamp) * nowPlaying.rate
        // 0.12 秒一档，歌词滚动比 0.3 秒一档顺很多；只在展开态跑，开销可接受。
        if abs(elapsed - nowPlaying.elapsed) > 0.12 {
            nowPlaying.elapsed = nowPlaying.duration > 0 ? min(elapsed, nowPlaying.duration) : elapsed
        }
    }
}
