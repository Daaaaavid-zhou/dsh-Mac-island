import AppKit
import Foundation

struct MediaRemoteHelperSnapshot: Codable, Equatable {
    var display: String
    var pid: Int32
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var elapsed: Double
    var rate: Double
    var artwork: String?

    var hasTrack: Bool { !title.isEmpty && duration > 0.5 }
    var isPlaying: Bool { rate > 0.01 }
    var artworkData: Data? { artwork.flatMap { Data(base64Encoded: $0) } }
}

/// MediaRemote 的私有接口只对 Apple 签名的进程放行；本 App 是 ad-hoc 签名，
/// 直接 dlopen 会拿到空数据。这里用系统自带的 swift 解释器跑一个常驻小脚本，
/// 由它读 Now Playing 并把 JSON 行通过管道送回来，控制和 seek 也从管道发过去。
final class MediaRemoteHelper {
    static let shared = MediaRemoteHelper()

    private let lock = NSLock()
    private var stored: MediaRemoteHelperSnapshot?

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var starting = false
    private var terminating = false
    private var restartWork: DispatchWorkItem?
    private var pendingCommands: [String] = []
    private var startedAt: Date?
    private var storedAt: Date?

    var latest: MediaRemoteHelperSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    /// 助手进程还活着，但已经太久没有吐出任何快照（或从未吐过）。
    /// 系统 MediaRemote 偶尔会在切换播放器后把回调挂住，此时重启助手即可恢复。
    var needsRestart: Bool {
        lock.lock()
        let started = startedAt
        let last = storedAt
        lock.unlock()
        guard let started, Date().timeIntervalSince(started) > 6 else { return false }
        guard let last else { return true }
        return Date().timeIntervalSince(last) > 4
    }

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stop()
        }
    }

    func startIfNeeded() {
        DispatchQueue.main.async { [weak self] in
            self?.startOnMain()
        }
    }

    func send(_ command: String) {
        // 助手刚启动时 input 还没接上；先排队，等 pipe 就绪后补发，
        // 避免用户第一次点播放/暂停时命令被静默丢掉。
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let input = self.input {
                input.write(Data((command + "\n").utf8))
            } else {
                self.pendingCommands.append(command)
                self.startOnMain()
            }
        }
    }

    /// 重启读数据的 swift 助手；进程退出后由 helperDidExit 统一拉起。
    func restart() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.terminating, let task = self.process else { return }
            self.input?.closeFile()
            self.input = nil
            self.lock.lock()
            self.stored = nil
            self.storedAt = nil
            self.lock.unlock()
            task.terminate()
        }
    }

    func stop() {
        terminating = true
        restartWork?.cancel()
        restartWork = nil
        input?.closeFile()
        input = nil
        pendingCommands.removeAll()
        process?.terminate()
        process = nil
        lock.lock()
        stored = nil
        storedAt = nil
        startedAt = nil
        lock.unlock()
    }

    private func startOnMain() {
        guard !terminating, process == nil, !starting else { return }
        starting = true
        let url = Self.scriptURL()
        do {
            try Self.script.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            starting = false
            return
        }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        task.arguments = [url.path]
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        task.standardInput = inputPipe
        task.standardOutput = outputPipe
        task.standardError = errorPipe
        task.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.helperDidExit() }
        }

        do {
            try task.run()
        } catch {
            starting = false
            scheduleRestart()
            return
        }

        process = task
        input = inputPipe.fileHandleForWriting
        starting = false
        lock.lock()
        startedAt = Date()
        lock.unlock()
        flushPendingCommands()
        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if !data.isEmpty { self?.consume(data) }
        }
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }
    }

    private func flushPendingCommands() {
        guard !pendingCommands.isEmpty, let input else { return }
        let commands = pendingCommands
        pendingCommands.removeAll()
        for command in commands {
            input.write(Data((command + "\n").utf8))
        }
    }

    private func helperDidExit() {
        process = nil
        input = nil
        lock.lock()
        stored = nil
        storedAt = nil
        startedAt = nil
        lock.unlock()
        guard !terminating else { return }
        scheduleRestart()
    }

    private func scheduleRestart() {
        guard !terminating, restartWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.restartWork = nil
            self?.startOnMain()
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 10) {
            let chunk = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !chunk.isEmpty,
                  let snapshot = try? JSONDecoder().decode(MediaRemoteHelperSnapshot.self, from: Data(chunk)) else {
                continue
            }
            lock.lock()
            stored = snapshot
            storedAt = Date()
            lock.unlock()
        }
    }

    private static func scriptURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("DynamicIsland", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("MediaRemoteHelper.swift")
    }

    private static let script = #"""
    import Foundation

    typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void
    typealias GetDisplayFn = @convention(c) (DispatchQueue, @escaping @convention(block) (CFString?) -> Void) -> Void
    typealias GetPIDFn = @convention(c) (DispatchQueue, @escaping @convention(block) (Int32) -> Void) -> Void
    typealias GetPlayingFn = @convention(c) (DispatchQueue, @escaping @convention(block) (Bool) -> Void) -> Void
    typealias SendCommandFn = @convention(c) (Int32, NSDictionary?) -> Void
    typealias SetElapsedFn = @convention(c) (Double) -> Void

    let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    func sym<T>(_ name: String, _ type: T.Type) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    let infoFn = sym("MRMediaRemoteGetNowPlayingInfo", GetInfoFn.self)
    let displayFn = sym("MRMediaRemoteGetNowPlayingApplicationDisplayID", GetDisplayFn.self)
    let pidFn = sym("MRMediaRemoteGetNowPlayingApplicationPID", GetPIDFn.self)
    let playingFn = sym("MRMediaRemoteGetNowPlayingApplicationIsPlaying", GetPlayingFn.self)
    let sendFn = sym("MRMediaRemoteSendCommand", SendCommandFn.self)
    let elapsedFn = sym("MRMediaRemoteSetElapsedTime", SetElapsedFn.self)

    func queryDisplay() -> String {
        guard let fn = displayFn else { return "" }
        var value: String?
        let sem = DispatchSemaphore(value: 0)
        fn(.global(qos: .userInitiated)) { result in
            value = result as String?
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 1)
        return value ?? ""
    }

    func queryPID() -> Int32 {
        guard let fn = pidFn else { return 0 }
        var value: Int32 = 0
        let sem = DispatchSemaphore(value: 0)
        fn(.global(qos: .userInitiated)) { result in
            value = result
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 1)
        return value
    }

    func queryPlaying() -> Bool? {
        guard let fn = playingFn else { return nil }
        var value: Bool?
        let sem = DispatchSemaphore(value: 0)
        fn(.global(qos: .userInitiated)) { result in
            value = result
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 1)
        return value
    }

    func queryInfo() -> [String: Any] {
        guard let fn = infoFn else { return [:] }
        var value: [String: Any] = [:]
        let sem = DispatchSemaphore(value: 0)
        fn(.global(qos: .userInitiated)) { result in
            value = result
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 1)
        return value
    }

    func emit(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return }
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data([10]))
    }

    DispatchQueue.global(qos: .utility).async {
        while let line = readLine() {
            let parts = line.split(separator: " ")
            guard let command = parts.first else { continue }
            switch command {
            case "play": sendFn?(0, nil)
            case "pause": sendFn?(1, nil)
            case "toggle": sendFn?(2, nil)
            case "next": sendFn?(4, nil)
            case "previous": sendFn?(5, nil)
            case "seek":
                if parts.count > 1, let value = Double(parts[1]) {
                    elapsedFn?(value)
                }
            default:
                break
            }
        }
    }

    while true {
        let info = queryInfo()
        let display = queryDisplay()
        let pid = queryPID()
        let title = info["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? ""
        let artist = info["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? ""
        let album = info["kMRMediaRemoteNowPlayingInfoAlbum"] as? String ?? ""
        let duration = (info["kMRMediaRemoteNowPlayingInfoDuration"] as? NSNumber)?.doubleValue ?? 0
        let elapsedRaw = (info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)?.doubleValue ?? 0
        let reportedRate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? 0
        // QQ 音乐暂停后 PlaybackRate 仍可能停在 1，必须用系统权威的 isPlaying 判断。
        let rate: Double
        if let isPlaying = queryPlaying() {
            rate = isPlaying ? max(0.01, reportedRate) : 0
        } else {
            rate = reportedRate
        }
        let timestamp = info["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date
        let elapsed = elapsedRaw + (timestamp.map { Date().timeIntervalSince($0) } ?? 0) * max(0, rate)
        var dict: [String: Any] = [
            "display": display,
            "pid": pid,
            "title": title,
            "artist": artist,
            "album": album,
            "duration": duration,
            "elapsed": elapsed,
            "rate": rate
        ]
        if let artwork = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data {
            dict["artwork"] = artwork.base64EncodedString()
        }
        emit(dict)
        usleep(800_000)
    }
    """#
}
