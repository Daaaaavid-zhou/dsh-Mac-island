import Foundation

/// 一个系统 VPN 配置。macOS 的 scutil --nc 把配置叫 service，这里在岛上当作“节点”展示。
struct VPNNode: Identifiable, Equatable, Sendable {
    enum Status: String, Sendable {
        case connected
        case connecting
        case disconnecting
        case disconnected
        case unknown

        var title: String {
            switch self {
            case .connected: return "已连接"
            case .connecting: return "连接中"
            case .disconnecting: return "断开中"
            case .disconnected: return "未连接"
            case .unknown: return "未知"
            }
        }
    }

    let id: String
    let name: String
    var status: Status
    /// 只读节点（例如第三方 IPsec 隧道）不能在 scutil --nc 里 start/stop。
    var controllable = true
    /// 曾经用过、但当前 scutil 列表里已经没有的节点；只作为历史入口展示。
    var isHistorical = false
    /// 由系统代理/PAC 合成的只读节点，不能走 scutil --nc start/stop。
    var isSystemProxy = false
    /// 系统代理的明细，例如“PAC · 127.0.0.1:51081”。
    var detail: String?
}

/// scutil --nwi 里的一条 VPN 隧道信息。
struct VPNTunnelInfo: Sendable {
    let server: String
}

/// 系统设置里开启的代理（HTTP/HTTPS/SOCKS/PAC）。第三方代理客户端常常只改这里，
/// 不会在 scutil --nc 里留下 VPN 服务，所以在 VPN 面板里补一条只读状态。
struct VPNProxyInfo: Sendable, Equatable {
    let detail: String
}

/// 直接调度 macOS 系统 VPN：scutil --nc list/start/stop。
/// 没有系统 VPN 配置时保持空态，并给出打开系统设置的入口。
@MainActor
final class VPNService: ObservableObject {
    static let shared = VPNService()

    @Published private(set) var nodes: [VPNNode] = []
    @Published private(set) var connectedName: String?
    @Published private(set) var connectedSince: Date?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isWorking = false

    private let recentKey = "island.vpn.recent"
    private let sincePrefix = "island.vpn.since."
    private var timer: Timer?
    private var started = false
    private var refreshing = false
    private var demoInitialized = false

    private var demoMode: Bool {
        ProcessInfo.processInfo.environment["ISLAND_VPN_DEMO"] == "1"
    }

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        refresh()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// 面板里按最近使用排序，最多三个；连接中的配置排第一。
    var recentNodes: [VPNNode] {
        Array(nodes.prefix(3))
    }

    var isConnected: Bool { connectedName != nil }
    var proxyActive: Bool { nodes.contains { $0.isSystemProxy } }

    func durationText(at date: Date = Date()) -> String {
        guard let since = connectedSince else { return "" }
        let seconds = max(0, Int(date.timeIntervalSince(since)))
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    func toggle(_ node: VPNNode) {
        guard node.controllable else { return }
        if demoMode {
            toggleDemo(node)
            return
        }
        if connectedName == node.name {
            disconnect(node)
        } else {
            connect(node)
        }
    }

    func connect(_ node: VPNNode) {
        guard node.controllable, !isWorking else { return }
        remember(node.name)
        isWorking = true
        errorMessage = nil
        Task.detached { [weak self] in
            let result = Self.run(["--nc", "start", node.name])
            await MainActor.run {
                guard let self else { return }
                self.isWorking = false
                if result.code != 0 || Self.looksLikeError(result.output) {
                    self.errorMessage = result.output.isEmpty ? "连接失败" : result.output
                }
                self.refresh(after: 0.4)
            }
        }
    }

    func disconnect(_ node: VPNNode) {
        guard node.controllable, !isWorking else { return }
        isWorking = true
        errorMessage = nil
        Task.detached { [weak self] in
            let result = Self.run(["--nc", "stop", node.name])
            await MainActor.run {
                guard let self else { return }
                self.isWorking = false
                if result.code != 0 || Self.looksLikeError(result.output) {
                    self.errorMessage = result.output.isEmpty ? "断开失败" : result.output
                }
                self.clearSince(node.name)
                self.refresh(after: 0.4)
            }
        }
    }

    func refresh(after delay: TimeInterval = 0) {
        guard !refreshing else { return }
        refreshing = true
        if demoMode {
            if !demoInitialized {
                demoInitialized = true
                applyDemo()
            }
            refreshing = false
            return
        }
        Task.detached { [weak self] in
            let listResult = Self.run(["--nc", "list"])
            let nwiResult = Self.run(["--nwi"])
            let proxyResult = Self.run(["--proxy"])
            let parsed = Self.parse(listResult.output)
            let tunnel = Self.parseTunnel(nwiResult.output)
            let proxy = Self.parseProxy(proxyResult.output)
            await MainActor.run {
                guard let self else { return }
                self.apply(parsed, tunnel: tunnel, proxy: proxy)
                self.refreshing = false
                if delay > 0 { self.scheduleRefresh(after: delay) }
            }
        }
    }

    private func scheduleRefresh(after delay: TimeInterval) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            self.refresh()
        }
    }

    private func apply(_ parsed: [VPNNode], tunnel: VPNTunnelInfo?, proxy: VPNProxyInfo?) {
        var all = parsed
        // 系统代理不是 VPN 服务，但它是“系统设置里已开启的网络配置”；
        // 放在最前面，让只开代理的机器也有可见状态。
        if let proxy {
            all.insert(
                VPNNode(
                    id: "system-proxy",
                    name: "系统代理",
                    status: .connected,
                    controllable: false,
                    isSystemProxy: true,
                    detail: proxy.detail
                ),
                at: 0
            )
        }
        // 第三方 IPsec 客户端（例如盘古）不会出现在 scutil --nc list 里，
        // 但 scutil --nwi 会显示 ipsec 隧道和 VPN server，这里补一个只读节点。
        let hasTunnel = tunnel?.server.isEmpty == false
        if hasTunnel, !all.contains(where: { $0.status == .connected }) {
            all.insert(
                VPNNode(
                    id: "system-tunnel",
                    name: "系统 VPN",
                    status: .connected,
                    controllable: false
                ),
                at: 0
            )
        }

        let connected = all.first { $0.status == .connected }
        // 在系统设置里连上的节点也要进入最近使用，而不是只在岛内点连接时才记。
        if let connected, !connected.isSystemProxy, !recentNames().contains(connected.name) {
            remember(connected.name)
        }
        let recent = recentNames()
        let currentNames = Set(all.map(\.name))
        // 保留最近使用、但系统列表里已经消失的节点，最多补到 3 条。
        let room = max(0, 3 - all.count)
        if room > 0 {
            all.append(contentsOf: recent
                .filter { !currentNames.contains($0) }
                .prefix(room)
                .map {
                    VPNNode(
                        id: "history:\($0)",
                        name: $0,
                        status: .unknown,
                        controllable: false,
                        isHistorical: true
                    )
                })
        }

        let ordered = all.enumerated().sorted { lhs, rhs in
            let lConnected = lhs.element.name == connected?.name
            let rConnected = rhs.element.name == connected?.name
            if lConnected != rConnected { return lConnected }
            let lRank = recent.firstIndex(of: lhs.element.name) ?? Int.max
            let rRank = recent.firstIndex(of: rhs.element.name) ?? Int.max
            if lRank != rRank { return lRank < rRank }
            return lhs.offset < rhs.offset
        }.map(\.element)
        nodes = ordered
        guard let connected else {
            if let name = connectedName { clearSince(name) }
            connectedName = nil
            connectedSince = nil
            return
        }

        if connectedName != connected.name {
            connectedName = connected.name
            let key = sincePrefix + connected.name
            let saved = UserDefaults.standard.double(forKey: key)
            if saved > 0 {
                connectedSince = Date(timeIntervalSince1970: saved)
            } else {
                let now = Date()
                connectedSince = now
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: key)
            }
        }
        if connectedSince == nil {
            connectedSince = Date()
        }
    }

    private func toggleDemo(_ node: VPNNode) {
        let connecting = connectedName != node.name
        for index in nodes.indices {
            nodes[index].status = nodes[index].name == node.name && connecting ? .connected : .disconnected
        }
        if connecting {
            connectedName = node.name
            connectedSince = Date().addingTimeInterval(-787)
        } else {
            connectedName = nil
            connectedSince = nil
        }
        errorMessage = nil
    }

    private func applyDemo() {
        let since = Date().addingTimeInterval(-787)
        nodes = [
            VPNNode(id: "demo-tokyo", name: "Tokyo · 01", status: .connected),
            VPNNode(id: "demo-singapore", name: "Singapore · 02", status: .disconnected),
            VPNNode(id: "demo-la", name: "Los Angeles · 03", status: .disconnected)
        ]
        connectedName = nodes[0].name
        connectedSince = since
        errorMessage = nil
    }

    private func recentNames() -> [String] {
        UserDefaults.standard.stringArray(forKey: recentKey) ?? []
    }

    private func remember(_ name: String) {
        var list = recentNames()
        list.removeAll { $0 == name }
        list.insert(name, at: 0)
        if list.count > 10 { list = Array(list.prefix(10)) }
        UserDefaults.standard.set(list, forKey: recentKey)
    }

    private func clearSince(_ name: String) {
        UserDefaults.standard.removeObject(forKey: sincePrefix + name)
    }

    private static func looksLikeError(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("error") || lower.contains("failed") || lower.contains("not found")
            || lower.contains("no service") || lower.contains("invalid")
    }

    nonisolated private static func parse(_ output: String) -> [VPNNode] {
        var result: [VPNNode] = []
        for raw in output.split(separator: "\n") {
            let line = String(raw)
            guard let open = line.firstIndex(of: "("),
                  let close = line[open...].firstIndex(of: ")") else { continue }
            let statusRaw = line[line.index(after: open)..<close]
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            guard let afterClose = line.index(close, offsetBy: 1, limitedBy: line.endIndex) else { continue }
            guard let q1 = line[afterClose...].firstIndex(of: "\""),
                  let q2 = line[line.index(after: q1)...].firstIndex(of: "\"") else { continue }
            let name = String(line[line.index(after: q1)..<q2])
            guard !name.isEmpty else { continue }
            let status: VPNNode.Status
            switch statusRaw {
            case "connected": status = .connected
            case "connecting": status = .connecting
            case "disconnecting": status = .disconnecting
            case "disconnected": status = .disconnected
            default: status = .unknown
            }
            if !result.contains(where: { $0.name == name }) {
                result.append(VPNNode(id: name, name: name, status: status))
            }
        }
        return result
    }

    /// 解析 scutil --proxy 的字典。第三方代理客户端通常只改系统代理（PAC/HTTP/SOCKS），
    /// 不会注册 VPN 服务；这里把它们当作只读的“系统代理”节点。
    nonisolated private static func parseProxy(_ output: String) -> VPNProxyInfo? {
        var values: [String: String] = [:]
        for raw in output.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("<"), !line.hasPrefix("}"), !line.isEmpty else { continue }
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]).trimmingCharacters(in: .whitespaces)
            let value = String(parts[1]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !value.isEmpty else { continue }
            values[key] = value
        }

        func enabled(_ key: String) -> Bool { values[key] == "1" }
        func endpoint(_ hostKey: String, _ portKey: String) -> String? {
            guard let host = values[hostKey], !host.isEmpty,
                  let port = values[portKey], !port.isEmpty else { return nil }
            return "\(host):\(port)"
        }

        if enabled("ProxyAutoConfigEnable") {
            let raw = values["ProxyAutoConfigURLString"] ?? ""
            if let url = URL(string: raw), let host = url.host {
                let port = url.port.map { ":\($0)" } ?? ""
                return VPNProxyInfo(detail: "PAC · \(host)\(port)")
            }
            return VPNProxyInfo(detail: "PAC 已开启")
        }
        if enabled("SOCKSEnable"), let address = endpoint("SOCKSProxy", "SOCKSPort") {
            return VPNProxyInfo(detail: "SOCKS · \(address)")
        }
        if enabled("HTTPSEnable"), let address = endpoint("HTTPSProxy", "HTTPSPort") {
            return VPNProxyInfo(detail: "HTTPS · \(address)")
        }
        if enabled("HTTPEnable"), let address = endpoint("HTTPProxy", "HTTPPort") {
            return VPNProxyInfo(detail: "HTTP · \(address)")
        }
        return nil
    }

    /// 解析 scutil --nwi 的 ipsec0 段：VPN 客户端建立的隧道不在 --nc 里，但这里会有
    /// “VPN server : 1.2.3.4” 和默认路由。
    nonisolated private static func parseTunnel(_ output: String) -> VPNTunnelInfo? {
        for raw in output.split(separator: "\n") {
            let line = String(raw)
            guard let range = line.range(of: "VPN server :") else { continue }
            var server = String(line[range.upperBound...])
                .trimmingCharacters(in: .whitespaces)
            if let cut = server.firstIndex(where: { $0 == " " || $0 == "\t" }) {
                server = String(server[..<cut])
            }
            if !server.isEmpty { return VPNTunnelInfo(server: server) }
        }
        return nil
    }

    nonisolated private static func run(_ arguments: [String]) -> (code: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/scutil")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            // Drain while the child can still write; waiting first can deadlock
            // once the combined stdout/stderr pipe buffer fills.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            return (process.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
