import AppKit
import Darwin
import Foundation
import ImageIO
import SwiftUI

/// 岛内相机：复用 dsh-camera（CamShot.app）的取景流与快门。
///
/// 不在岛进程里单开 AVCaptureSession：实际采集、归档命名、镜像偏好都留在
/// CamShot 侧，岛只负责把 320×320 的取景帧画出来，并把快门结果接回界面。
/// 归档成片保留 CamShot 写出的像素方向，岛不做翻转或重新编码。
/// 但 TCC 会把内嵌 CamShot 的相机请求归到宿主进程，宿主 Info.plist 仍需
/// NSCameraUsageDescription，权限也记在灵动岛名下。
@MainActor
final class CameraService: ObservableObject {
    static let shared = CameraService()

    @Published private(set) var frame: NSImage?
    @Published private(set) var lastShot: URL?
    @Published private(set) var lastShotImage: NSImage?
    @Published private(set) var status = "相机未启动"
    @Published private(set) var running = false
    @Published private(set) var busy = false
    @Published private(set) var appURL: URL?
    /// 取景框已经拖出成独立小窗；窗口控制器据此让岛保持展开。
    @Published private(set) var previewDetached = false
    /// 正在把取景框从岛里拖出来（含刚按下、还没越过拖动阈值）。
    @Published private(set) var previewTearingOff = false
    /// 浮窗拖到岛附近：原取景位显示灰色中空吸附框，松手收回岛内。
    @Published private(set) var snapHintVisible = false

    var hasApp: Bool { appURL != nil }
    var canShoot: Bool { appURL != nil && !busy }
    var needsPermission: Bool { status.contains("权限") }

    private let liveDirectory: URL
    private let archiveDirectory: URL
    private var pollTask: Task<Void, Never>?
    private var shootTask: Task<Void, Never>?
    private var generation = 0
    private var streamStartedAt = Date.distantPast
    private var lastFrameDate: Date?
    private var decoding = false
    private var streamReady = false
    private var stopping = false
    private var reportedFailure = false

    private var liveFile: URL { liveDirectory.appendingPathComponent("live.jpg") }
    private var pidFile: URL { liveDirectory.appendingPathComponent("stream.pid") }
    private var stopFile: URL { liveDirectory.appendingPathComponent("stop") }
    private var logFile: URL { liveDirectory.appendingPathComponent("stream.log") }

    private init() {
        let fileManager = FileManager.default
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        liveDirectory = caches
            .appendingPathComponent("local.dsh.dynamicisland", isDirectory: true)
            .appendingPathComponent("camera-live", isDirectory: true)

        let pictures = fileManager.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        archiveDirectory = pictures.appendingPathComponent("CamShot", isDirectory: true)

        appURL = Self.resolveApp()
        if let latest = Self.newestShot(in: archiveDirectory, since: .distantPast) {
            lastShot = latest
            lastShotImage = Self.thumbnail(at: latest)
        }
    }

    // MARK: - 取景

    func start() {
        guard !running else { return }
        guard let app = appURL ?? Self.resolveApp() else {
            appURL = nil
            running = false
            frame = nil
            status = "未找到 CamShot"
            return
        }

        appURL = app
        prepareLiveDirectory()
        running = true
        busy = false
        streamReady = false
        reportedFailure = false
        frame = nil
        lastFrameDate = nil
        decoding = false
        streamStartedAt = Date()
        generation += 1
        let currentGeneration = generation
        status = "正在打开相机…"
        startPolling()

        if let pid = readPID(), isAlive(pid), freshFrame() {
            status = "取景中"
            return
        }

        if let pid = readPID(), isAlive(pid) {
            // 旧取景进程还在但画面已经断了：先请它退出，再启动一份新的。
            writeStop()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let self, self.running, self.generation == currentGeneration else { return }
                self.terminateIfOurs(pid)
                self.cleanLiveFiles()
                self.launchStream(app, generation: currentGeneration)
            }
            return
        }

        cleanLiveFiles()
        launchStream(app, generation: currentGeneration)
    }

    func stop() {
        guard !stopping else { return }
        stopping = true
        defer { stopping = false }
        attachPreview()
        CameraPreviewWindowController.shared.close()
        previewTearingOff = false
        guard running || pollTask != nil else { return }
        generation += 1
        running = false
        busy = false
        streamReady = false
        reportedFailure = false
        frame = nil
        lastFrameDate = nil
        decoding = false
        pollTask?.cancel()
        pollTask = nil
        shootTask?.cancel()
        shootTask = nil
        status = "相机已关闭"

        prepareLiveDirectory()
        writeStop()

        let currentGeneration = generation
        if let pid = readPID(), isAlive(pid) {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard let self, self.generation == currentGeneration else { return }
                self.terminateIfOurs(pid)
            }
        }
    }

    /// 在岛内预览上按下鼠标：先记录屏幕矩形，越过阈值后由浮窗控制器 1:1 接管。
    func armPreviewTearOff(from screenFrame: NSRect, at startPoint: NSPoint) {
        guard running, !previewDetached, !previewTearingOff, frame != nil else { return }
        guard CameraPreviewWindowController.shared.armTearOff(from: screenFrame, at: startPoint, onClose: { [weak self] in
            self?.attachPreview()
        }) else { return }
        IslandWindowController.shared?.pinForCameraPreview()
    }

    /// 浮窗已经建立，开始隐藏岛内预览并阻止岛在拖动中收起。
    func previewTearOffDidBegin() {
        guard !previewDetached else { return }
        withAnimation(.easeInOut(duration: 0.22)) {
            previewTearingOff = true
        }
        IslandWindowController.shared?.pinForCameraPreview()
    }

    /// 拖出结束：detached=true 保留浮窗并让岛切到展开态控件；false 收回岛内。
    func finishPreviewTearOff(detached: Bool) {
        setPreviewSnapHint(false)
        withAnimation(.easeInOut(duration: 0.22)) {
            previewTearingOff = false
            previewDetached = detached
        }
        if detached {
            IslandWindowController.shared?.pinForCameraPreview()
        }
    }

    func attachPreview() {
        setPreviewSnapHint(false)
        let wasDetached = previewDetached
        guard wasDetached || previewTearingOff || CameraPreviewWindowController.shared.isVisible else { return }
        withAnimation(.easeInOut(duration: 0.22)) {
            previewDetached = false
            previewTearingOff = false
        }
        CameraPreviewWindowController.shared.close()
        // 岛已经收起或切走时，关掉浮窗后没有内嵌画面在消费帧，顺手停流。
        if wasDetached, IslandWindowController.shared?.isCameraPanelVisible != true {
            stop()
        }
    }

    /// 浮窗靠近/离开岛时更新吸附提示；只在状态变化时触发 SwiftUI 刷新。
    func setPreviewSnapHint(_ visible: Bool) {
        guard snapHintVisible != visible else { return }
        snapHintVisible = visible
    }

    /// 退出前立即收掉取景进程，不依赖 1.2 秒的延迟终止。
    func shutdown() {
        attachPreview()
        CameraPreviewWindowController.shared.close()
        previewTearingOff = false
        generation += 1
        running = false
        busy = false
        streamReady = false
        reportedFailure = false
        frame = nil
        lastFrameDate = nil
        decoding = false
        pollTask?.cancel()
        pollTask = nil
        shootTask?.cancel()
        shootTask = nil
        prepareLiveDirectory()
        writeStop()
        if let pid = readPID(), isAlive(pid) {
            terminateIfOurs(pid)
        }
        try? FileManager.default.removeItem(at: pidFile)
    }

    /// 上次实例被强杀时可能留下取景进程；启动时先收掉，避免相机一直开着。
    func reclaimOrphanedStream() {
        prepareLiveDirectory()
        guard let pid = readPID(), isAlive(pid) else {
            try? FileManager.default.removeItem(at: pidFile)
            return
        }
        writeStop()
        terminateIfOurs(pid)
        try? FileManager.default.removeItem(at: pidFile)
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.poll()
                // CamShot 的 live.jpg 约 28fps 写入；33ms 轮询才能跟上，不再只看到 12fps。
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
        }
    }

    private func poll() {
        guard running else { return }

        let attributes = try? FileManager.default.attributesOfItem(atPath: liveFile.path)
        let modified = attributes?[.modificationDate] as? Date
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        if let modified, modified != lastFrameDate, size > 0 {
            lastFrameDate = modified
            loadFrame()
        }

        if !streamReady, !reportedFailure,
           Date().timeIntervalSince(streamStartedAt) > 3.8 {
            reportedFailure = true
            status = streamFailureStatus()
        }
    }

    private func loadFrame() {
        guard !decoding else { return }
        decoding = true
        let url = liveFile
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = Self.decodeImage(at: url)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.decoding = false
                guard self.running else { return }
                guard let image else { return }
                self.frame = image
                if !self.streamReady {
                    self.streamReady = true
                    if !self.busy { self.status = "取景中" }
                }
            }
        }
    }

    private func launchStream(_ app: URL, generation currentGeneration: Int) {
        guard running, generation == currentGeneration else { return }
        status = "正在打开相机…"
        streamStartedAt = Date()
        reportedFailure = false
        guard launch(app, arguments: ["--args", "--stream", "--live-dir", liveDirectory.path]) else {
            status = "无法启动 CamShot"
            return
        }
    }

    // MARK: - 快门

    func shoot() {
        guard !busy, let app = appURL else { return }
        busy = true
        reportedFailure = false
        status = "拍摄中…"

        let since = Date()
        let archive = archiveDirectory
        guard launch(app, arguments: ["--args", "--shoot"]) else {
            busy = false
            status = "无法启动 CamShot"
            return
        }

        shootTask?.cancel()
        shootTask = Task { [weak self] in
            let shot = await Self.waitForShot(in: archive, since: since, timeout: 20)
            guard let self, !Task.isCancelled, let shot else {
                guard let self, !Task.isCancelled else { return }
                self.busy = false
                self.status = self.shootFailureStatus()
                return
            }
            guard !Task.isCancelled else { return }
            self.busy = false
            self.lastShot = shot
            self.lastShotImage = Self.thumbnail(at: shot)
            self.status = "已保存 \(Self.clock.string(from: Date()))"
            DebugLog.line("camera shot saved \(shot.lastPathComponent)")
        }
    }

    func copyLastShot() {
        guard let lastShot else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects([lastShot as NSURL])
        status = "已复制到剪贴板"
    }

    func openArchive() {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: archiveDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(archiveDirectory)
    }

    func openApp() {
        guard let appURL else { return }
        NSWorkspace.shared.open(appURL)
    }

    func openCameraSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - 状态

    private func streamFailureStatus() -> String {
        let log = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        if log.contains("NOT-READY") {
            return log.contains("authorized=false") ? "CamShot 没有相机权限" : "相机没有启动"
        }
        if log.contains("FAILED") {
            return "相机被占用或不可用"
        }
        return "相机没有响应"
    }

    private func shootFailureStatus() -> String {
        let sidecar = archiveDirectory.appendingPathComponent("last-shoot.log")
        let log = (try? String(contentsOf: sidecar, encoding: .utf8)) ?? ""
        if log.contains("没有相机权限") || log.contains("NOT-READY") {
            return "CamShot 没有相机权限"
        }
        return "拍摄失败，请重试"
    }

    // MARK: - 文件与进程

    private func prepareLiveDirectory() {
        try? FileManager.default.createDirectory(
            at: liveDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private func cleanLiveFiles() {
        prepareLiveDirectory()
        for url in [stopFile, pidFile, liveFile, logFile] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func freshFrame() -> Bool {
        guard let values = try? liveFile.resourceValues(forKeys: [.contentModificationDateKey]),
              let date = values.contentModificationDate else {
            return false
        }
        return Date().timeIntervalSince(date) < 1.5
    }

    private func writeStop() {
        prepareLiveDirectory()
        try? Data("stop".utf8).write(to: stopFile, options: .atomic)
    }

    private func readPID() -> pid_t? {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8) else { return nil }
        guard let value = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return value
    }

    private func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0
    }

    private func terminateIfOurs(_ pid: pid_t) {
        guard isAlive(pid),
              let application = NSRunningApplication(processIdentifier: pid),
              application.bundleIdentifier == "com.local.camshot" else { return }
        application.terminate()
    }

    @discardableResult
    private func launch(_ app: URL, arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", "-a", app.path] + arguments
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - 静态工具

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static func resolveApp() -> URL? {
        let fileManager = FileManager.default
        var candidates: [URL] = []
        if let raw = ProcessInfo.processInfo.environment["CAMSHOT_APP"], !raw.isEmpty {
            candidates.append(URL(fileURLWithPath: raw))
        }
        candidates.append(URL(fileURLWithPath: "/Applications/CamShot.app"))
        let home = fileManager.homeDirectoryForCurrentUser
        candidates.append(home.appendingPathComponent("Applications/CamShot.app"))
        // 随包的 CamShot 用于独立安装；本机已经装过并授权过的版本优先，避免重复授权。
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("CamShot.app") {
            candidates.append(bundled)
        }
        // dsh-camera 插件把 CamShot 放在自己的 vendor 目录里，不一定会被 LaunchServices 收录。
        let dsh = home.appendingPathComponent(".dsh", isDirectory: true)
        candidates.append(dsh.appendingPathComponent("plugin-src/camshot-harness/vendor/CamShot.app"))
        if let profiles = try? fileManager.contentsOfDirectory(
            at: dsh.appendingPathComponent("profiles", isDirectory: true),
            includingPropertiesForKeys: nil
        ) {
            for profile in profiles {
                candidates.append(
                    profile.appendingPathComponent("node_modules/camshot-harness/vendor/CamShot.app")
                )
            }
        }
        if let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.local.camshot") {
            candidates.append(found)
        }
        return candidates.first { url in
            fileManager.fileExists(atPath: url.appendingPathComponent("Contents/MacOS/CamShot").path)
        }
    }

    nonisolated private static func waitForShot(
        in archive: URL,
        since: Date,
        timeout: TimeInterval
    ) async -> URL? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let file = newestShot(in: archive, since: since.addingTimeInterval(-0.4)),
               isSettled(file) {
                return file
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        return nil
    }

    nonisolated private static func newestShot(in archive: URL, since: Date) -> URL? {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: archive,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tiff"]
        var best: (url: URL, date: Date)?
        for case let url as URL in enumerator {
            guard extensions.contains(url.pathExtension.lowercased()) else { continue }
            guard let values = try? url.resourceValues(
                forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
            ), values.isRegularFile == true,
               let date = values.contentModificationDate,
               date >= since,
               (values.fileSize ?? 0) > 1024 else { continue }
            if best == nil || date > best!.date {
                best = (url, date)
            }
        }
        return best?.url
    }

    nonisolated private static func isSettled(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), data.count > 1024 else { return false }
        let ext = url.pathExtension.lowercased()
        if ext == "jpg" || ext == "jpeg" {
            return data.count >= 2 && data[data.count - 2] == 0xFF && data[data.count - 1] == 0xD9
        }
        return true
    }

    nonisolated private static func decodeImage(at url: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    nonisolated private static func thumbnail(at url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 240
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
