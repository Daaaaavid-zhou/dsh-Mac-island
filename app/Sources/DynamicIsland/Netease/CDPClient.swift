import Foundation
import Network

/// 跟网易云内置 CEF 的 DevTools 端点通信的最小 WebSocket 客户端。
/// 只处理文本帧，够本机联动用。
final class CDPClient {
    private let queue = DispatchQueue(label: "local.dsh.island.cdp")
    private var conn: NWConnection?
    private var buffer = Data()
    private var handshaken = false
    private var nextID = 1
    private var pending: [Int: (Any?) -> Void] = [:]
    private var alive = false

    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?

    func open(host: String = "127.0.0.1", port: UInt16 = 9222, path: String) {
        queue.async {
            self.closeInternal()
            let c = NWConnection(host: .init(host), port: .init(rawValue: port)!, using: .tcp)
            self.conn = c
            c.stateUpdateHandler = { [weak self] state in
                guard let self, c === self.conn else { return }
                switch state {
                case .ready:
                    self.sendHandshake(path: path)
                case .failed, .cancelled:
                    self.dropConnection()
                default:
                    break
                }
            }
            c.start(queue: self.queue)
            self.readMore(c)
        }
    }

    func close() {
        queue.async { self.closeInternal() }
    }

    /// 只在 queue 上调用：取消旧连接并把等待中的回调安全地送回主线程。
    private func closeInternal() {
        alive = false
        handshaken = false
        conn?.cancel()
        conn = nil
        buffer.removeAll()
        let waiters = pending
        pending.removeAll()
        for (_, cb) in waiters {
            DispatchQueue.main.async { cb(nil) }
        }
    }

    /// 发一个 CDP 指令，回传 result 里的 value（或整个 result）。
    func call(_ method: String, params: [String: Any] = [:], completion: @escaping (Any?) -> Void) {
        queue.async {
            guard self.handshaken else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let id = self.nextID
            self.nextID += 1
            self.pending[id] = completion
            let payload: [String: Any] = ["id": id, "method": method, "params": params]
            guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.sendFrame(opcode: 0x1, payload: data)
            self.queue.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self, let cb = self.pending.removeValue(forKey: id) else { return }
                DispatchQueue.main.async { cb(nil) }
            }
        }
    }

    func evaluate(_ expression: String, completion: @escaping (Any?) -> Void) {
        call("Runtime.evaluate",
             params: ["expression": expression, "returnByValue": true, "awaitPromise": true],
             completion: completion)
    }

    // MARK: - 握手与收发

    private func sendHandshake(path: String) {
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { bytes[i] = UInt8.random(in: 0...255) }
        let key = Data(bytes).base64EncodedString()
        let request = "GET \(path) HTTP/1.1\r\nHost: 127.0.0.1:9222\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n"
        conn?.send(content: Data(request.utf8), completion: .contentProcessed { _ in })
    }

    private func readMore(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, complete, error in
            guard let self, c === self.conn else { return }
            if error != nil { self.dropConnection(); return }
            if let data, !data.isEmpty {
                self.queue.async {
                    self.ingest(data)
                    if complete { self.dropConnection() }
                }
            } else if complete {
                self.dropConnection()
            }
            if !complete { self.readMore(c) }
        }
    }

    private func ingest(_ data: Data) {
        buffer.append(data)
        if !handshaken {
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return }
            let head = String(data: buffer[..<end.lowerBound], encoding: .utf8) ?? ""
            buffer.removeSubrange(..<end.upperBound)
            guard head.contains("101") else { dropConnection(); return }
            handshaken = true
            alive = true
            DispatchQueue.main.async { self.onOpen?() }
        }
        while let frame = nextFrame() {
            switch frame.opcode {
            case 0x1:
                handleText(frame.payload)
            case 0x9:
                sendFrame(opcode: 0xA, payload: frame.payload)
            case 0x8:
                dropConnection()
                return
            default:
                break
            }
        }
    }

    private struct Frame {
        let opcode: UInt8
        let payload: Data
    }

    private func nextFrame() -> Frame? {
        guard buffer.count >= 2 else { return nil }
        let b0 = buffer[buffer.startIndex]
        let b1 = buffer[buffer.startIndex + 1]
        let opcode = b0 & 0x0F
        let masked = (b1 & 0x80) != 0
        var length = Int(b1 & 0x7F)
        var offset = 2
        if length == 126 {
            guard buffer.count >= 4 else { return nil }
            length = Int(buffer[buffer.startIndex + 2]) << 8 | Int(buffer[buffer.startIndex + 3])
            offset = 4
        } else if length == 127 {
            guard buffer.count >= 10 else { return nil }
            var big: UInt64 = 0
            for i in 0..<8 { big = (big << 8) | UInt64(buffer[buffer.startIndex + 2 + i]) }
            length = Int(big)
            offset = 10
        }
        var maskKey: [UInt8] = []
        if masked {
            guard buffer.count >= offset + 4 else { return nil }
            maskKey = Array(buffer[(buffer.startIndex + offset)..<(buffer.startIndex + offset + 4)])
            offset += 4
        }
        guard buffer.count >= offset + length else { return nil }
        var payload = Data(buffer[(buffer.startIndex + offset)..<(buffer.startIndex + offset + length)])
        if masked && !maskKey.isEmpty {
            for i in 0..<payload.count { payload[i] ^= maskKey[i % 4] }
        }
        buffer.removeSubrange(..<(buffer.startIndex + offset + length))
        return Frame(opcode: opcode, payload: payload)
    }

    private func handleText(_ payload: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let id = obj["id"] as? Int,
              let callback = pending.removeValue(forKey: id) else { return }
        var value: Any?
        if let result = obj["result"] as? [String: Any] {
            if let inner = result["result"] as? [String: Any], let v = inner["value"] {
                value = v
            } else {
                value = result
            }
        }
        DispatchQueue.main.async { callback(value) }
    }

    private func sendFrame(opcode: UInt8, payload: Data) {
        guard let conn else { return }
        var out = Data()
        out.append(0x80 | opcode)
        let n = payload.count
        if n < 126 {
            out.append(0x80 | UInt8(n))
        } else if n < 65536 {
            out.append(0x80 | 126)
            out.append(UInt8((n >> 8) & 0xFF))
            out.append(UInt8(n & 0xFF))
        } else {
            out.append(0x80 | 127)
            let big = UInt64(n)
            for i in (0..<8).reversed() { out.append(UInt8((big >> (UInt64(i) * 8)) & 0xFF)) }
        }
        let key: [UInt8] = [UInt8.random(in: 0...255), UInt8.random(in: 0...255),
                            UInt8.random(in: 0...255), UInt8.random(in: 0...255)]
        out.append(contentsOf: key)
        var body = [UInt8](payload)
        for i in 0..<body.count { body[i] ^= key[i % 4] }
        out.append(contentsOf: body)
        conn.send(content: out, completion: .contentProcessed { _ in })
    }

    private func dropConnection() {
        guard alive || conn != nil else { return }
        alive = false
        handshaken = false
        conn?.cancel()
        conn = nil
        buffer.removeAll()
        let waiters = pending
        pending.removeAll()
        for (_, cb) in waiters { DispatchQueue.main.async { cb(nil) } }
        DispatchQueue.main.async { self.onClose?() }
    }
}
