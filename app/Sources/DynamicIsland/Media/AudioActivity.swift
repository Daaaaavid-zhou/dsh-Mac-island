import AppKit
import Combine
import CoreAudio

/// 通用音源检测：问 CoreAudio「现在谁在往外送声音」。
///
/// MediaRemote 在 macOS 27 上对第三方返回空数据，所以拿不到系统级的 Now Playing；
/// 这里退一步，只判断哪些进程打开了输出流，并把"岛运行期间刚开始出声"的进程当作当前来源。
/// 启动时就已经在出声的进程只记为基线，不参与选择，避免剪映这类常驻音频管线被误判成正在播放。
///
/// 只认音乐 / 视频播放器：白名单里的客户端，以及 Info.plist 分类为 music / video 的应用。
/// 一没声音就消失；自己、系统守护进程和网易云除外（网易云走 CDP，能拿到封面、歌词和控制）。
///
/// 性能：CoreAudio 枚举和辅助功能读窗口标题都很慢，全部放到后台串行队列；
/// 主线程只做「谁该被选中」这点轻量判断，避免悬停动画被卡住。
@MainActor
final class AudioActivity: ObservableObject {
    static let shared = AudioActivity()

    struct Source: Equatable {
        let pid: pid_t
        let bundleID: String
        let name: String
        /// 从窗口标题读到的内容标题（视频名 / 网页标题）；读不到就是 nil。
        let title: String?
        let icon: NSImage?
    }

    /// 当前正在出声的应用；nil 表示没有（或只有基线进程）。
    @Published private(set) var current: Source?
    /// 当前来源开始出声的时间；用来比较同时播放时谁最后开始。
    @Published private(set) var currentStartedAt: Date?

    /// 最近用过的外部播放源（不含网易云，网易云由 CDP 单独管理）。
    /// 只存 bundleID 与名字，图标按需取，避免把 NSImage 序列化。
    struct KnownSource: Identifiable, Equatable {
        var id: String { bundleID }
        let bundleID: String
        let name: String
    }

    @Published private(set) var recent: [KnownSource] = []

    private static let recentKey = "island.recentSources"

    private struct Info {
        let bundleID: String
        let name: String
    }

    private var timer: Timer?
    private var started = false
    private let scanQueue = DispatchQueue(label: "local.dsh.island.audio", qos: .utility)
    private let axQueue = DispatchQueue(label: "local.dsh.island.ax", qos: .utility)
    private var scanning = false
    private var lastScanStartedAt: Date?
    private var infos: [pid_t: Info] = [:]
    /// pid -> 开始出声的时间。基线进程记 .distantPast，永远不会被选中。
    private var since: [pid_t: Date] = [:]
    /// pid -> 连续几轮检测到在出声。用来滤掉提示音那种一闪而过的声音。
    private var streak: [pid_t: Int] = [:]
    /// pid 第一次被发现时是否属于基线（启动前就在出声），决定它能不能被选中。
    private var baselineMark: [pid_t: Bool] = [:]
    private var lastTitleAt: [pid_t: Date] = [:]
    private var iconCache: [String: NSImage] = [:]
    private var askedForAccessibility = false

    private init() {
        if let saved = UserDefaults.standard.array(forKey: Self.recentKey) as? [[String: String]] {
            var loaded: [KnownSource] = []
            var seen = Set<String>()
            for dict in saved {
                guard let raw = dict["bundleID"], let name = dict["name"], !raw.isEmpty else { continue }
                // 旧版本曾把音频 Helper（com.bilibili.bilibiliPC.helper）写进 recent，
                // 归一成宿主后会和正常条目显示成两个相同图标，必须在这里去重。
                let bundleID = Self.normalizedBundleID(raw)
                // 剪映这类剪辑软件可能带着 video 分类被旧版本记进 recent，加载时一并清理。
                guard !AudioScanner.isExcluded(bundleID) else { continue }
                guard seen.insert(bundleID).inserted else { continue }
                loaded.append(KnownSource(bundleID: bundleID, name: name))
            }
            recent = Array(loaded.prefix(3))
            if recent.count != saved.count { persistRecent() }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        applyDetection(AudioScanner.detect(), baseline: true)
        // 岛上要直接显示“正在播放”的应用：启动时已经在放媒体的（比如先开了 B站 再开岛）
        // 也立即提升为来源，不用等用户手动点“刷新”。
        promoteBaseline()
        let t = Timer(timeInterval: 1.5, repeats: true) { _ in
            MainActor.assumeIsolated { AudioActivity.shared.requestScan() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 应用退出时停掉定时检测；在途的后台扫描结果可以安全丢弃，下次启动会重新建立基线。
    func stop() {
        timer?.invalidate()
        timer = nil
        started = false
    }

    /// 手动「重新检测」：把此刻正在出声的进程提升为可选来源（前台 App 优先）。
    /// 启动时就已经在放的东西只记为基线，用户明确要求时才认。
    func promoteBaseline() {
        let detected = AudioScanner.detect()
        guard !detected.isEmpty else { return }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var stamp = Date()
        // 启动后第一轮检测时 since 还是 nil（要连续两轮才写入基线），
        // 所以 nil 和 .distantPast 都要提升，否则“启动时已在播放”永远上不了岛。
        for source in detected where since[source.pid] == nil || since[source.pid] == .distantPast {
            since[source.pid] = stamp
            stamp = stamp.addingTimeInterval(0.001)
        }
        if let front, detected.contains(where: { $0.pid == front }) {
            since[front] = stamp.addingTimeInterval(1)
        }
        applyDetection(detected, baseline: false)
    }

    // MARK: - 扫描

    private func requestScan() {
        guard !scanning else { return }
        // 普通模式维持 1.5 秒；低电量约 3 秒一轮。手动提升来源、面板与模式切换仍立即响应。
        if PowerService.shared.isLowPowerMode, let lastScanStartedAt,
           Date().timeIntervalSince(lastScanStartedAt) < 2.8 { return }
        scanning = true
        lastScanStartedAt = Date()
        scanQueue.async { [weak self] in
            let detected = AudioScanner.detect()
            Task { @MainActor in
                guard let self else { return }
                self.scanning = false
                self.applyDetection(detected, baseline: false)
            }
        }
    }

    private func applyDetection(_ detected: [DetectedSource], baseline: Bool) {
        let now = Date()
        var live: [pid_t: DetectedSource] = [:]
        live.reserveCapacity(detected.count)
        for source in detected {
            live[source.pid] = source
            if infos[source.pid] == nil {
                infos[source.pid] = Info(bundleID: source.bundleID, name: source.name)
            }
            if streak[source.pid] == nil { baselineMark[source.pid] = baseline }
            streak[source.pid, default: 0] += 1
        }
        for pid in streak.keys where live[pid] == nil {
            streak.removeValue(forKey: pid)
            since.removeValue(forKey: pid)
            baselineMark.removeValue(forKey: pid)
            infos.removeValue(forKey: pid)
            lastTitleAt.removeValue(forKey: pid)
        }

        // 连续两轮（约 3 秒）都在出声才算数，避免系统提示音让岛闪一下
        for pid in live.keys where since[pid] == nil && streak[pid, default: 0] >= 2 {
            since[pid] = (baselineMark[pid] ?? true) ? .distantPast : now
        }

        // 最近开始出声的那个才是当前来源；基线进程（distantPast）不算。
        var best: (pid: pid_t, time: Date)?
        for (pid, time) in since where time > .distantPast {
            if best == nil || time > best!.time { best = (pid, time) }
        }

        guard let pid = best?.pid, let info = infos[pid] else {
            if current != nil {
                current = nil
                currentStartedAt = nil
            }
            return
        }
        if current?.pid == pid {
            refreshTitleIfNeeded(pid: pid, info: info, force: false)
            return
        }
        ensureAccessibility()
        currentStartedAt = best!.time
        current = Source(pid: pid, bundleID: info.bundleID, name: info.name,
                         title: nil, icon: icon(for: info))
        recordRecent(bundleID: info.bundleID, name: info.name)
        refreshTitleIfNeeded(pid: pid, info: info, force: true)
    }

    // MARK: - 窗口标题（视频名 / 网页标题）

    /// 读窗口标题需要「辅助功能」权限。第一次出现外部媒体时才请求，拒绝也不影响其它功能。
    private func ensureAccessibility() {
        if AXIsProcessTrusted() { return }
        guard !askedForAccessibility else { return }
        askedForAccessibility = true
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// 标题最多每 3 秒读一次，而且放到后台队列：Chromium 的 AX 查询可能阻塞几百毫秒。
    private func refreshTitleIfNeeded(pid: pid_t, info: Info, force: Bool) {
        guard AXIsProcessTrusted() else { return }
        if !force, let last = lastTitleAt[pid], Date().timeIntervalSince(last) < 3 { return }
        lastTitleAt[pid] = Date()
        axQueue.async { [weak self] in
            let title = AudioScanner.contentTitle(pid: pid, bundleID: info.bundleID, appName: info.name)
            Task { @MainActor in
                guard let self, self.current?.pid == pid, self.current?.title != title else { return }
                self.current = Source(pid: pid, bundleID: info.bundleID, name: info.name,
                                      title: title, icon: self.icon(for: info))
            }
        }
    }

    // MARK: - 图标

    private func icon(for info: Info) -> NSImage? {
        if let cached = iconCache[info.name] { return cached }
        guard let image = AudioScanner.icon(bundleID: info.bundleID) else { return nil }
        iconCache[info.name] = image
        return image
    }

    /// 给播放源选择器取图标（网易云也用同一套）。
    func icon(forBundleID bundleID: String) -> NSImage? {
        AudioScanner.icon(bundleID: bundleID)
    }

    /// 统一成宿主 App 的 bundle id：音频 Helper 和宿主在播放源里算同一个源。
    static func normalizedBundleID(_ bundleID: String) -> String {
        AudioScanner.hostBundleID(bundleID) ?? bundleID
    }

    /// 记住最近用过的三个外部播放源，重复出现时提到最前面。
    private func recordRecent(bundleID rawBundleID: String, name: String) {
        let bundleID = Self.normalizedBundleID(rawBundleID)
        guard !bundleID.isEmpty, !name.isEmpty else { return }
        if recent.first?.bundleID == bundleID {
            if recent[0].name != name {
                recent[0] = KnownSource(bundleID: bundleID, name: name)
                persistRecent()
            }
            return
        }
        var list = recent.filter { $0.bundleID != bundleID }
        list.insert(KnownSource(bundleID: bundleID, name: name), at: 0)
        if list.count > 3 { list = Array(list.prefix(3)) }
        recent = list
        persistRecent()
    }

    private func persistRecent() {
        let payload = recent.map { ["bundleID": $0.bundleID, "name": $0.name] }
        UserDefaults.standard.set(payload, forKey: Self.recentKey)
    }
}

// MARK: - 后台扫描（CoreAudio / 辅助功能 / 应用信息）

private struct DetectedSource {
    let pid: pid_t
    let bundleID: String
    let name: String
}

private enum AudioScanner {
    static let selfPid = ProcessInfo.processInfo.processIdentifier

    /// 自己 / 系统进程 / 网易云（走 CDP，能拿到封面、歌词和控制）都不算外部来源。
    private static let excludedBundles: Set<String> = [
        "com.netease.163music",
        "com.lemon.lvpro", // 剪映专业版：剪辑软件，不算播放源
        "local.dsh.dynamicisland",
        "com.deepseek.dsh.helper",
        "com.deepseek.dsh",
        "com.apple.controlcenter",
        "com.apple.assistantd",
        "com.apple.audiomxd",
        "com.apple.mediaremoted",
        "com.apple.CoreSpeech",
        "com.apple.speech.synthesis.framework"
    ]

    /// 主流音乐 / 视频播放器（宿主 App 的 bundle id）。
    /// 网易云不在这里：它走 CDP，能拿到封面、歌词和控制。
    /// 哔哩哔哩的 LSApplicationCategoryType 竟然是 developer-tools，所以视频客户端必须靠白名单。
    private static let mediaBundles: Set<String> = [
        "com.apple.Music",
        "com.apple.QuickTimePlayerX",
        "com.apple.TV",
        "com.apple.podcasts",
        "com.tencent.QQMusicMac",
        "com.spotify.client",
        "com.colliderli.iina",
        "org.videolan.vlc",
        "com.bilibili.bilibiliPC",
        "com.kugou.mac.Music",
        "com.kuwo.mac",
        // 浏览器播放网页视频 / 音频也算媒体
        "com.google.Chrome",
        "com.apple.Safari",
        "company.thebrowser.Browser",
        "com.microsoft.edgemac",
        "org.mozilla.firefox"
    ]

    private static let cacheLock = NSLock()
    private static var iconCache: [String: NSImage] = [:]
    private static var appNameCache: [String: String] = [:]
    /// bundle id -> 是否属于 music / video 分类（白名单之外的兜底）。
    private static var categoryCache: [String: Bool] = [:]

    static func detect() -> [DetectedSource] {
        var result: [DetectedSource] = []
        for object in processObjects() {
            guard let pid = pid(of: object), pid > 0, pid != selfPid else { continue }
            guard isRunningOutput(object) else { continue }
            let bundleID = bundleID(of: object)
            let host = hostBundleID(bundleID) ?? bundleID
            if isExcluded(bundleID) || isExcluded(host) { continue }
            // 只让音乐 / 视频播放器上岛：剪辑、会议、语音备忘录这类应用不再出现。
            guard isMediaApp(bundleID: bundleID) else { continue }
            // com.apple.* 只认真正的窗口应用，跳过各种守护进程与系统提示音，
            // 否则每来一条通知岛都会闪一下。
            if host.hasPrefix("com.apple.") {
                guard NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular else { continue }
            }
            let name = displayName(pid: pid, bundleID: bundleID)
            if name.isEmpty { continue }
            // 音频往往由 Helper 进程输出；岛上统一用宿主 App 的 bundle id，
            // 这样 B站/Chrome 的播放源、图标和 BiliRemote 才能对上。
            result.append(DetectedSource(pid: pid, bundleID: host, name: name))
        }
        return result
    }

    /// 窗口标题：helper 进程没有窗口，要去宿主 App 那边读。
    static func contentTitle(pid: pid_t, bundleID: String, appName: String) -> String? {
        guard let raw = windowTitle(pid: windowPid(for: pid, bundleID: bundleID)) else { return nil }
        return cleanTitle(raw, appName: appName)
    }

    static func icon(bundleID: String) -> NSImage? {
        let host = hostBundleID(bundleID) ?? bundleID
        guard !host.isEmpty else { return nil }
        cacheLock.lock()
        let cached = iconCache[host]
        cacheLock.unlock()
        if let cached { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: host) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cacheLock.lock()
        iconCache[host] = image
        cacheLock.unlock()
        return image
    }

    // MARK: 选择

    static func isExcluded(_ bundleID: String) -> Bool {
        if excludedBundles.contains(bundleID) { return true }
        if bundleID.hasPrefix("com.apple.speech") { return true }
        if bundleID.hasPrefix("com.apple.Siri") { return true }
        return false
    }

    /// 音乐 / 视频播放器：白名单优先，其次看宿主 App 的 Info.plist 分类。
    private static func isMediaApp(bundleID: String) -> Bool {
        let host = hostBundleID(bundleID) ?? bundleID
        if mediaBundles.contains(host) || mediaBundles.contains(bundleID) { return true }
        return hasMediaCategory(host)
    }

    /// 白名单之外的兜底：宿主 App 的 LSApplicationCategoryType 是 music / video。
    private static func hasMediaCategory(_ bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        cacheLock.lock()
        let cached = categoryCache[bundleID]
        cacheLock.unlock()
        if let cached { return cached }
        var isMedia = false
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let bundle = Bundle(url: url),
           let category = bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String {
            isMedia = category == "public.app-category.music" || category == "public.app-category.video"
        }
        cacheLock.lock()
        categoryCache[bundleID] = isMedia
        cacheLock.unlock()
        return isMedia
    }

    private static func displayName(pid: pid_t, bundleID: String) -> String {
        // helper 自己的名字会是「Google Chrome Helper」，优先用宿主 App 的名字
        if let host = hostBundleID(bundleID), let name = appName(forBundle: host) { return name }
        if let name = NSRunningApplication(processIdentifier: pid)?.localizedName, !name.isEmpty { return name }
        if let name = appName(forBundle: bundleID) { return name }
        if let name = executableName(pid: pid) { return name }
        return bundleID
    }

    private static func appName(forBundle bundleID: String) -> String? {
        guard !bundleID.isEmpty else { return nil }
        cacheLock.lock()
        let cached = appNameCache[bundleID]
        cacheLock.unlock()
        if let cached { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = (Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        cacheLock.lock()
        appNameCache[bundleID] = name
        cacheLock.unlock()
        return name
    }

    private static func executableName(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).lastPathComponent
    }

    static func hostBundleID(_ bundleID: String) -> String? {
        guard let range = bundleID.range(of: ".helper") else { return nil }
        return String(bundleID[..<range.lowerBound])
    }

    private static func windowPid(for pid: pid_t, bundleID: String) -> pid_t {
        guard let host = hostBundleID(bundleID) else { return pid }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: host)
        if let app = apps.first(where: { $0.activationPolicy == .regular }) ?? apps.first {
            return app.processIdentifier
        }
        return pid
    }

    // MARK: 辅助功能

    private static func windowTitle(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute, kAXWindowsAttribute] {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success, let value else { continue }
            let type = CFGetTypeID(value)
            if type == AXUIElementGetTypeID() {
                let window = unsafeBitCast(value, to: AXUIElement.self)
                if let text = title(of: window) { return text }
            } else if type == CFArrayGetTypeID() {
                let array = unsafeBitCast(value, to: CFArray.self)
                for index in 0..<CFArrayGetCount(array) {
                    guard let raw = CFArrayGetValueAtIndex(array, index) else { continue }
                    let window = Unmanaged<AXUIElement>.fromOpaque(raw).takeUnretainedValue()
                    if let text = title(of: window) { return text }
                }
            }
        }
        return nil
    }

    private static func title(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value) == .success,
              let text = value as? String else { return nil }
        return text
    }

    /// 去掉「 - Google Chrome」这类尾巴；窗口标题等于应用名时视为没有标题。
    private static func cleanTitle(_ raw: String, appName: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffixes = [
            " - Google Chrome", " - Microsoft Edge", " — Mozilla Firefox", " - Safari", " — Safari",
            " - 哔哩哔哩", " - bilibili", " - IINA", " - VLC media player",
            " - QuickTime Player", " - Spotify", " - Music", " - Apple Music"
        ]
        for suffix in suffixes where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
            break
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != appName else { return nil }
        return text
    }

    // MARK: CoreAudio

    private static func processObjects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var list = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &list) == noErr else {
            return []
        }
        return list
    }

    private static func pid(of object: AudioObjectID) -> pid_t? {
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &pid) == noErr else { return nil }
        return pid
    }

    private static func isRunningOutput(_ object: AudioObjectID) -> Bool {
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return false }
        return value != 0
    }

    private static func bundleID(of object: AudioObjectID) -> String {
        var value: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return "" }
        return value as String
    }
}
