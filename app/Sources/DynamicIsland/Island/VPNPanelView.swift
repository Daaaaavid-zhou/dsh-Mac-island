import AppKit
import SwiftUI

/// 与参考图一致的 5 格圆角图标：深色胶囊外壳 + 5 条白色竖条。
struct VPNGlyph: View {
    var size: CGFloat = 12
    var opacity: Double = 1
    var color: Color = .white

    var body: some View {
        let shellW = size
        let shellH = size * 0.62
        let barW = size * 0.10
        let barH = shellH * 0.58
        let gap = size * 0.072
        HStack(spacing: gap) {
            ForEach(0..<5, id: \.self) { _ in
                RoundedRectangle(cornerRadius: barW * 0.4, style: .continuous)
                    .fill(color.opacity(0.94))
                    .frame(width: barW, height: barH)
            }
        }
        .frame(width: shellW, height: shellH)
        .background(
            RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
                .fill(color.opacity(0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
                .strokeBorder(color.opacity(0.10), lineWidth: 0.5)
        )
        .opacity(opacity)
    }
}

/// 岛内的系统 VPN 面板：最近三个配置、连接状态与使用时长。
struct VPNPanelView: View {
    @ObservedObject var vpn: VPNService = VPNService.shared
    @Environment(\.islandAppearance) private var appearance

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            if vpn.recentNodes.isEmpty {
                empty
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(spacing: 4) {
                        ForEach(vpn.recentNodes) { node in
                            row(node, now: context.date)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { vpn.start() }
    }

    private var header: some View {
        HStack(spacing: 6) {
            VPNGlyph(size: 12.5, opacity: 0.82)
            Text("VPN")
                .islandFont(size: 11.5, weight: .semibold)
                .foregroundStyle(.white.opacity(0.9))
            if vpn.proxyActive {
                Text("代理已开启")
                    .islandFont(size: 8.5, weight: .medium)
                    .foregroundStyle(Color(red: 0.40, green: 0.86, blue: 0.56))
            } else if vpn.isConnected {
                Text("已连接")
                    .islandFont(size: 8.5, weight: .medium)
                    .foregroundStyle(Color(red: 0.40, green: 0.86, blue: 0.56))
            } else if !vpn.recentNodes.isEmpty && vpn.recentNodes.allSatisfy({ $0.isHistorical }) {
                Text("未配置")
                    .islandFont(size: 8.5, weight: .medium)
                    .foregroundStyle(.white.opacity(0.3))
            }
            Spacer(minLength: 4)
            if let error = vpn.errorMessage, !error.isEmpty {
                Text(error)
                    .islandFont(size: 8, weight: .regular)
                    .foregroundStyle(.white.opacity(0.38))
                    .lineLimit(1)
            }
            Button {
                vpn.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(vpn.isWorking ? 0.28 : 0.48))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
        }
    }

    private var empty: some View {
        HStack(spacing: 10) {
            Text("系统 VPN 未配置")
                .islandFont(size: 10.5, weight: .medium)
                .foregroundStyle(.white.opacity(0.72))
            Spacer(minLength: 4)
            Button("打开 VPN 设置") {
                openSettings()
            }
            .buttonStyle(.plain)
            .islandFont(size: 9, weight: .semibold)
            .foregroundStyle(.white.opacity(0.88))
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(0.10))
            )
        }
        .padding(.top, 3)
    }

    private func row(_ node: VPNNode, now: Date) -> some View {
        let connected = node.status == .connected
        let accent = nodeAccents[node.id] ?? accentPalette[0]
        let action = actionTitle(for: node, connected: connected)
        let actionFill: Color = connected
            ? Color.white.opacity(0.10)
            : (node.isHistorical ? Color.white.opacity(0.07) : accent.opacity(0.24))
        return Button {
            if node.controllable {
                vpn.toggle(node)
            } else {
                openSettings()
            }
        } label: {
            HStack(spacing: 7) {
                Text(shortCode(for: node.name))
                    .islandFont(size: 7.8, weight: .bold, design: .rounded)
                    .foregroundStyle(connected ? Color.white : accent.opacity(0.95))
                    .minimumScaleFactor(0.7)
                    .frame(width: 20, height: 20)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(accent.opacity(connected ? 0.92 : 0.16))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(accent.opacity(connected ? 0 : 0.18), lineWidth: 0.5)
                    )

                if appearance.fontScale > 1 {
                    // 放大字号后两行会超过固定 24pt 行高：改为名称与状态同一基线，
                    // 行高、图标和按钮尺寸保持不变。
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(node.name)
                            .islandFont(size: 10.5, weight: .medium)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Circle()
                                .fill(dotColor(node.status))
                                .frame(width: 4.5, height: 4.5)
                            Text(statusText(for: node, connected: connected, now: now))
                                .islandFont(size: 8.3, weight: .regular)
                                .foregroundStyle(connected
                                    ? Color(red: 0.40, green: 0.86, blue: 0.56)
                                    : .white.opacity(node.isHistorical ? 0.3 : 0.38))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(node.name)
                            .islandFont(size: 10.5, weight: .medium)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Circle()
                                .fill(dotColor(node.status))
                                .frame(width: 4.5, height: 4.5)
                            Text(statusText(for: node, connected: connected, now: now))
                                .islandFont(size: 8.3, weight: .regular)
                                .foregroundStyle(connected
                                    ? Color(red: 0.40, green: 0.86, blue: 0.56)
                                    : .white.opacity(node.isHistorical ? 0.3 : 0.38))
                                .monospacedDigit()
                        }
                    }
                }
                Spacer(minLength: 4)
                if node.status == .connecting || node.status == .disconnecting {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.55)
                        .frame(width: 22, height: 18)
                } else {
                    Text(action)
                        .islandFont(size: 8.8, weight: .semibold)
                        .foregroundStyle(connected
                            ? .white.opacity(0.76)
                            : .white.opacity(node.isHistorical ? 0.48 : 0.95))
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(actionFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(connected ? Color.white.opacity(0.06) : Color.clear,
                                              lineWidth: 0.5)
                        )
                }
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(connected ? accent.opacity(0.11) : Color.white.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(connected ? accent.opacity(0.28) : Color.clear, lineWidth: 0.6)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(vpn.isWorking)
        .help(node.isSystemProxy
              ? "系统设置里开启的代理；点「设置」打开网络设置"
              : (node.isHistorical ? "最近使用过，当前系统配置里已移除" : "\(action) \(node.name)"))
    }

    private func statusText(for node: VPNNode, connected: Bool, now: Date) -> String {
        if node.isSystemProxy {
            return "已开启 · \(node.detail ?? "系统代理")"
        }
        if connected { return "已连接 · \(vpn.durationText(at: now))" }
        if node.isHistorical { return "最近使用 · 不可用" }
        return node.status.title
    }

    private func actionTitle(for node: VPNNode, connected: Bool) -> String {
        if node.isSystemProxy { return "设置" }
        if connected { return node.controllable ? "断开" : "设置" }
        return node.isHistorical ? "设置" : "连接"
    }

    /// 从节点名生成稳定的两字母标识：Tokyo → TO、Los Angeles → LA、Singapore → SI。
    private func shortCode(for name: String) -> String {
        if name == "系统代理" { return "PX" }
        if name.contains("系统") { return "SYS" }
        let cleaned = name.replacingOccurrences(of: "·", with: " ")
        let words = cleaned.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
            .filter { word in !word.allSatisfy { $0.isNumber } }
        guard let first = words.first else { return "VPN" }
        if words.count > 1 {
            return (String(first.prefix(1)) + String(words[1].prefix(1))).uppercased()
        }
        return String(first.prefix(2)).uppercased()
    }

    private var accentPalette: [Color] {
        [
            Color(red: 0.36, green: 0.67, blue: 1.00),
            Color(red: 0.69, green: 0.55, blue: 1.00),
            Color(red: 1.00, green: 0.65, blue: 0.34),
            Color(red: 0.33, green: 0.82, blue: 0.75),
            Color(red: 1.00, green: 0.53, blue: 0.72),
            Color(red: 0.45, green: 0.84, blue: 0.55)
        ]
    }

    /// 每个节点一个稳定色；同一屏内的 3 个节点保证不撞色。
    private var nodeAccents: [String: Color] {
        let palette = accentPalette
        var used = Set<Int>()
        var result: [String: Color] = [:]
        for node in vpn.recentNodes {
            var index = accentIndex(for: node.name, count: palette.count)
            for _ in 0..<palette.count {
                if !used.contains(index) { break }
                index = (index + 1) % palette.count
            }
            used.insert(index)
            result[node.id] = palette[index]
        }
        return result
    }

    private func accentIndex(for name: String, count: Int) -> Int {
        var hash: UInt32 = 2_166_136_261
        for scalar in name.unicodeScalars {
            hash ^= UInt32(scalar.value)
            hash = hash &* 16_777_619
        }
        return Int(hash % UInt32(count))
    }

    private func dotColor(_ status: VPNNode.Status) -> Color {
        switch status {
        case .connected: return Color(red: 0.37, green: 0.86, blue: 0.53)
        case .connecting, .disconnecting: return Color(red: 1.0, green: 0.72, blue: 0.22)
        default: return Color.white.opacity(0.24)
        }
    }

    private func openSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.Network-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.network"
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }
}
