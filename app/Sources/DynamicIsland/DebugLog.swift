import Foundation

/// 只在 ISLAND_DEBUG=1 时往 /tmp/island_ui.log 追加一行，排查交互问题用。
enum DebugLog {
    static let enabled = ProcessInfo.processInfo.environment["ISLAND_DEBUG"] == "1"

    static func line(_ text: String) {
        guard enabled else { return }
        let stamp = String(format: "%.3f", Date().timeIntervalSince1970)
        let line = stamp + " " + text + "\n"
        let url = URL(fileURLWithPath: "/tmp/island_ui.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
