import AppKit
import SwiftUI

/// 岛内的系统 VPN 面板：最近三个配置、连接状态与使用时长。
struct VPNPanelView: View {
    @ObservedObject var vpn: VPNService = VPNService.shared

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
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.82))
            Text("VPN")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            if vpn.isConnected {
                Text("已连接")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.40, green: 0.86, blue: 0.56))
            } else {
                Text("最近使用")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.32))
            }
            Spacer(minLength: 4)
            if let error = vpn.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.system(size: 8, weight: .regular))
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
            VStack(alignment: .leading, spacing: 2) {
                Text("系统 VPN 未配置")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                Text("先在系统设置里添加 VPN；之后这里会列出最近 3 个")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.white.opacity(0.36))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("打开 VPN 设置") {
                openSettings()
            }
            .buttonStyle(.plain)
            .font(.system(size: 9, weight: .semibold))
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
        return Button {
            vpn.toggle(node)
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(dotColor(node.status))
                    .frame(width: 5, height: 5)
                VStack(alignment: .leading, spacing: 1) {
                    Text(node.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                    Text(connected ? "已连接 · \(vpn.durationText(at: now))" : node.status.title)
                        .font(.system(size: 8.3, weight: .regular))
                        .foregroundStyle(connected
                            ? Color(red: 0.40, green: 0.86, blue: 0.56)
                            : .white.opacity(0.38))
                        .monospacedDigit()
                }
                Spacer(minLength: 4)
                if node.status == .connecting || node.status == .disconnecting {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.55)
                        .frame(width: 22, height: 18)
                } else {
                    Text(connected ? "断开" : "连接")
                        .font(.system(size: 8.8, weight: .semibold))
                        .foregroundStyle(connected ? .white.opacity(0.72) : .white.opacity(0.88))
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(connected ? 0.08 : 0.12))
                        )
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(connected ? 0.075 : 0.045))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(vpn.isWorking)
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
