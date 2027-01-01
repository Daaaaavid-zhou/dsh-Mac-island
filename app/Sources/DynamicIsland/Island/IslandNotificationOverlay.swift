import AppKit
import SwiftUI

/// 岛里的消息队列。整列通知共用一块外层玻璃面，内部用留白、细分隔线和字号区分层级，
/// 不再给每组和每条消息套一层圆角卡片；收起态同应用多条消息只在底部露出细叠层线。
struct IslandNotificationOverlay: View {
    @ObservedObject var model: IslandViewModel
    @Environment(\.islandAppearance) private var appearance

    var body: some View {
        VStack(spacing: 0) {
            if model.notificationExpanded {
                ForEach(model.notificationGroups) { group in
                    expandedGroup(group, isLast: group.id == model.notificationGroups.last?.id)
                        .frame(height: IslandViewModel.notificationExpandedSlotHeight(for: group, appearance: appearance), alignment: .top)
                }
            } else {
                ForEach(model.notificationGroups) { group in
                    collapsedGroup(group, isLast: group.id == model.notificationGroups.last?.id)
                        .frame(height: IslandViewModel.notificationCollapsedSlotHeight(for: group, appearance: appearance), alignment: .top)
                }
            }
        }
        .frame(width: IslandMetrics.expandedWidth - surfaceBleed * 2, alignment: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, model.designTopInset)
        // 整列共用一层很轻的压暗，白字在浅色玻璃上仍然清楚；外轮廓仍只有岛体本身。
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.16), Color.black.opacity(0.32)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .background(Color.clear.contentShape(Rectangle()))
        .environment(\.colorScheme, .dark)
    }

    private var surfaceBleed: CGFloat { 8 }

    // MARK: - Collapsed cards

    private func collapsedGroup(_ group: IslandNotificationGroup, isLast: Bool) -> some View {
        let count = group.messages.count
        let peek = IslandViewModel.notificationPeekCount(for: count)
        let slot = IslandViewModel.notificationCollapsedSlotHeight(for: group, appearance: appearance)
        let cardHeight = group.messages.first.map {
            IslandNotificationMetrics.collapsedHeight(for: $0, appearance: appearance)
        } ?? slot
        return VStack(spacing: 0) {
            if let newest = group.messages.first {
                Button(action: { IslandWindowController.shared?.handleNotificationGroupTap(group) }) {
                    collapsedCard(group: group, message: newest)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.appName)，\(group.messages.count) 条消息，\(newest.title)，\(newest.body)")
                .accessibilityHint(count > 1 ? "点击展开消息队列" : "点击打开并移除这条消息")
                .frame(height: cardHeight, alignment: .top)
            }
            if peek > 0 {
                peekEdges(peek)
                    .frame(height: CGFloat(peek) * IslandViewModel.notificationPeekHeight)
            }
        }
        .frame(height: slot, alignment: .top)
        .overlay(alignment: .bottom) {
            if !isLast { groupSeparator }
        }
    }

    /// 同应用还有后续消息时，只用两道细线提示下面还压着消息，不再叠整张圆角卡。
    private func peekEdges(_ peek: Int) -> some View {
        VStack(spacing: 2) {
            if peek >= 2 {
                Capsule()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: 1.3)
                    .padding(.horizontal, 92)
            }
            Capsule()
                .fill(Color.white.opacity(0.16))
                .frame(height: 1.3)
                .padding(.horizontal, 72)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func collapsedCard(group: IslandNotificationGroup, message: IslandMessage) -> some View {
        HStack(alignment: .top, spacing: 11) {
            NotificationAppIcon(bundleID: group.bundleID, appName: group.appName, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(group.appName)
                        .islandFont(size: 11.5, weight: .semibold)
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if group.messages.count > 1 {
                        Text("\(group.messages.count) 条")
                            .islandFont(size: 10.5, weight: .semibold)
                            .foregroundStyle(.white.opacity(0.88))
                            .padding(.horizontal, 7)
                            .frame(height: 19)
                            .background(Capsule().fill(Color.white.opacity(0.13)))
                    }
                }
                Text(message.title)
                    .islandFont(size: 15, weight: .semibold)
                    .foregroundStyle(.white.opacity(0.98))
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                Text(message.body)
                    .islandFont(size: 12.3, weight: .medium)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 15)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
    }

    // MARK: - Expanded groups

    private func expandedGroup(_ group: IslandNotificationGroup, isLast: Bool) -> some View {
        let count = group.messages.count
        let slot = IslandViewModel.notificationExpandedSlotHeight(for: group, appearance: appearance)
        return VStack(spacing: 6) {
            HStack(spacing: 7) {
                NotificationAppIcon(bundleID: group.bundleID, appName: group.appName, size: 20)
                Text(group.appName)
                    .islandFont(size: 11.5, weight: .semibold)
                    .foregroundStyle(.white.opacity(0.76))
                    .lineLimit(1)
                Text("\(count) 条")
                    .islandFont(size: 10.8, weight: .semibold)
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(Capsule().fill(Color.white.opacity(0.11)))
                Spacer(minLength: 0)
            }
            .frame(height: 20)

            VStack(spacing: 0) {
                ForEach(Array(group.messages.enumerated()), id: \.element.id) { pair in
                    let message = pair.element
                    Button(action: { IslandWindowController.shared?.openNotificationMessage(message) }) {
                        messageRow(message, height: IslandNotificationMetrics.expandedRowHeight(for: message, appearance: appearance))
                            .overlay(alignment: .bottom) {
                                if pair.offset < group.messages.count - 1 { rowSeparator }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(group.appName)，\(message.title)，\(message.body)")
                    .accessibilityHint("打开\(group.appName)并移除这条消息")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(height: slot, alignment: .top)
        .overlay(alignment: .bottom) {
            if !isLast { groupSeparator }
        }
    }

    private var groupSeparator: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(height: 0.5)
            .padding(.horizontal, 18)
            .allowsHitTesting(false)
    }

    private var rowSeparator: some View {
        Rectangle()
            .fill(Color.white.opacity(0.11))
            .frame(height: 0.5)
            .padding(.horizontal, 8)
            .allowsHitTesting(false)
    }

    private func messageRow(_ message: IslandMessage, height: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(message.title)
                    .islandFont(size: 13.5, weight: .semibold)
                    .foregroundStyle(.white.opacity(0.98))
                    .lineLimit(1)
                Text(message.body)
                    .islandFont(size: 12.2, weight: .medium)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.40))
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height)
        .contentShape(Rectangle())
    }
}

private struct NotificationAppIcon: View {
    let bundleID: String
    let appName: String
    let size: CGFloat

    var body: some View {
        Group {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(Color.white.opacity(0.13))
                    Text(String(appName.prefix(1)))
                        .islandFont(size: size * 0.46, weight: .semibold)
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
        }
        .frame(width: size, height: size)
    }
}
