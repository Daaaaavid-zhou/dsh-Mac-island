import SwiftUI

/// 设置里的「通知」页：总开关关闭时只留开关本身；开启后依次是接入状态、所需权限、实时预览和各应用来源开关。
struct NotificationSettingsPane: View {
    let state: SettingsWindowState
    @ObservedObject private var service = SystemNotificationService.shared

    private var readiness: NotificationReadiness { service.readiness }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            inIslandToggle

            if service.inIslandEnabled {
                Group {
                    statusCard
                    permissionsCard
                    if service.hasAnyEnabledApp {
                        NotificationIslandPreview(model: state.notificationPreviewModel)
                            .transition(.identity)
                    }
                    sourceTogglesCard
                }
                .transition(.opacity)
            }

            Spacer(minLength: 0)
        }
        .padding(.leading, 44)
        .padding(.trailing, 40)
        .padding(.top, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.18), value: service.inIslandEnabled)
        .onChange(of: service.disabledAppIDs) { _, _ in
            // 关闭最后一个来源时预览直接移除并静止落位，不做胶囊回收或弹动。
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                state.refreshNotificationPreviewSources()
            }
        }
    }

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("需要的能力")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SettingsPalette.secondaryText)

            permissionRow(
                symbol: "externaldrive.badge.checkmark",
                title: "完全磁盘访问权限",
                granted: !readiness.needsDisk
            )
            permissionRow(
                symbol: "accessibility",
                title: "辅助功能权限",
                granted: !readiness.needsAX
            )
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(SettingsPalette.cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(SettingsPalette.cardBorder, lineWidth: 1)
                )
        )
    }

    /// 三个来源各自独立控制，全部默认开启；关闭即不再把该应用的消息接上岛。
    private var sourceTogglesCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(SystemNotificationService.supportedSources.enumerated()), id: \.element.id) { index, source in
                sourceToggleRow(source)
                if index < SystemNotificationService.supportedSources.count - 1 {
                    Rectangle()
                        .fill(SettingsPalette.cardBorder)
                        .frame(height: 1)
                        .padding(.horizontal, 18)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(SettingsPalette.cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(SettingsPalette.cardBorder, lineWidth: 1)
                )
        )
    }

    private func sourceToggleRow(_ source: NotificationAppSource) -> some View {
        let enabled = service.isAppEnabled(source.id)
        let turningOffLast = enabled && service.enabledAppCount == 1
        return Button {
            service.setAppEnabled(source.id, !enabled)
        } label: {
            HStack(spacing: 12) {
                sourceIcon(source)
                Text(source.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SettingsPalette.text)
                Spacer(minLength: 8)
                InkSwitch(
                    isOn: enabled,
                    accent: SettingsPalette.accent,
                    surface: SettingsPalette.switchKnob,
                    ink: SettingsPalette.accent,
                    animated: !turningOffLast
                )
                .frame(width: 46, height: 25)
                .allowsHitTesting(false)
            }
            .padding(.horizontal, 18)
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(source.name)
        .accessibilityValue(enabled ? "开启" : "关闭")
        .accessibilityAddTraits(enabled ? .isSelected : [])
        .accessibilityHint(enabled ? "点按关闭" : "点按开启")
    }

    @ViewBuilder
    private func sourceIcon(_ source: NotificationAppSource) -> some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.id) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 22, height: 22)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(SettingsPalette.secondaryText.opacity(0.13))
                Text(String(source.name.prefix(1)))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SettingsPalette.secondaryText)
            }
            .frame(width: 22, height: 22)
        }
    }

    /// 整个标题行可点；不附加说明文案，预览由开关直接控制。
    private var inIslandToggle: some View {
        Button {
            service.setInIslandEnabled(!service.inIslandEnabled)
        } label: {
            HStack(spacing: 10) {
                Text("岛内通知")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SettingsPalette.text)
                Spacer(minLength: 8)
                InkSwitch(
                    isOn: service.inIslandEnabled,
                    accent: SettingsPalette.accent,
                    surface: SettingsPalette.switchKnob,
                    ink: SettingsPalette.accent
                )
                .frame(width: 46, height: 25)
                .allowsHitTesting(false)
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(SettingsPalette.cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(SettingsPalette.cardBorder, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("岛内通知")
        .accessibilityValue(service.inIslandEnabled ? "开启" : "关闭")
        .accessibilityAddTraits(service.inIslandEnabled ? .isSelected : [])
        .accessibilityHint(service.inIslandEnabled ? "点按关闭" : "点按开启")
    }

    private var statusCard: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: readiness.isReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(readiness.isReady ? Color.green : Color.orange)
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 0) {
                Text(readiness.isReady ? "通知接入已就绪" : "还需要系统授权")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(SettingsPalette.text)
            }

            Spacer(minLength: 8)

            if !readiness.isReady {
                Button("打开系统设置") {
                    _ = service.openRequiredSettings()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(SettingsPalette.accent)
                )
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(SettingsPalette.accent.opacity(0.065))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(SettingsPalette.accent.opacity(0.2), lineWidth: 1)
                )
        )
    }

    private func permissionRow(symbol: String, title: String, granted: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(SettingsPalette.secondaryText)
                .frame(width: 24, height: 24)
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SettingsPalette.text)
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(granted ? Color.green : Color.orange)
                Text(granted ? "已授权" : "未授权")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(granted ? Color.green : Color.orange)
            }
            Spacer(minLength: 0)
        }
    }

}
