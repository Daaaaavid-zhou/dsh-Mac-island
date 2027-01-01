import AppKit

/// 接住从 Finder 拖进来的文件，松手后交给 AirDrop。
final class DropContainerView: NSView {
    var onEnter: ((Int) -> Void)?
    var onExit: (() -> Void)?
    var onDrop: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private static let debugOn = ProcessInfo.processInfo.environment["ISLAND_DEBUG"] == "1"

    private func logLine(_ text: String) {
        guard Self.debugOn else { return }
        guard let data = ("\(Date().timeIntervalSince1970) " + text + "\n").data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/island_drop.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    private func fileURLs(from sender: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let objects = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options)
        return (objects as? [URL]) ?? []
    }

    /// 相机缩略图拖出的照片也不应该触发隔空投送：拖回岛内等于取消这次拖拽。
    private func isCameraThumbnailDrag(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.types?.contains(.cameraPhotoThumbnail) == true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !isCameraThumbnailDrag(sender) else { return [] }
        let files = fileURLs(from: sender)
        guard !files.isEmpty else { return [] }
        logLine("enter count=\(files.count) frame=\(frame) mouse=\(NSEvent.mouseLocation)")
        onEnter?(files.count)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !isCameraThumbnailDrag(sender) else { return [] }
        let files = fileURLs(from: sender)
        return files.isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        guard let sender, !isCameraThumbnailDrag(sender) else { return }
        logLine("exit mouse=\(NSEvent.mouseLocation)")
        onExit?()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !isCameraThumbnailDrag(sender) else { return false }
        let files = fileURLs(from: sender)
        guard !files.isEmpty else { return false }
        logLine("performDrop count=\(files.count)")
        onDrop?(files)
        return true
    }
}
