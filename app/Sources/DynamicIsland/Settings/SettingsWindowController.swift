import AppKit
import Combine
import SwiftUI

/// 独立设置窗口的顶层分区。只负责导航，不承载具体设置项。
enum IslandSettingsSection: String, CaseIterable, Identifiable {
    case appearance
    case features
    case notifications

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: return "外观"
        case .features: return "功能"
        case .notifications: return "通知"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: return "circle.lefthalf.filled"
        case .features: return "square.grid.2x2"
        case .notifications: return "bell"
        }
    }
}

/// 独立设置窗口的界面状态。当前命令行工具的 SwiftUI 宏插件不完整，避免使用 @State。
@MainActor
final class SettingsWindowState: ObservableObject {
    @Published var selection: IslandSettingsSection = .appearance
    @Published var hovered: IslandSettingsSection?
    @Published var appearanceDraft: IslandAppearanceSnapshot
    @Published var openFontMenu: IslandFontMenuKind?
    @Published var hoveredFontID: String?
    @Published var isAdjustingFontScale = false
    /// 预览复用真实展开岛的视图树，但只读草稿外观，不碰屏幕上的真实岛。
    let previewModel: IslandViewModel
    /// 通知页预览：直接跑真实通知队列视图和已保存外观。
    let notificationPreviewModel: IslandViewModel
    let previewMotion: IslandTransitionDriver
    let islandModel: IslandViewModel
    let featureDrag = FeaturesDragState()

    init() {
        appearanceDraft = IslandAppearanceSettings.shared.current
        let model = IslandViewModel()
        model.expanded = true
        model.section = .media
        model.topInset = 37.5
        model.notchWidth = 208
        model.screenScale = 1
        previewModel = model
        let notificationModel = IslandViewModel()
        notificationModel.expanded = true
        notificationModel.topInset = 37.5
        notificationModel.notchWidth = 208
        notificationModel.screenScale = 1
        notificationModel.notificationExpanded = false
        notificationPreviewModel = notificationModel
        let motion = IslandTransitionDriver()
        motion.snap(to: .zero, progress: 1)
        previewMotion = motion
        islandModel = IslandWindowController.shared?.model ?? IslandViewModel()
        refreshNotificationPreviewSources()
    }

    /// 预览示例只展示当前仍启用的来源；全部关闭时由页面隐藏预览。
    func refreshNotificationPreviewSources() {
        let service = SystemNotificationService.shared
        guard let source = SystemNotificationService.supportedSources.first(where: { service.isAppEnabled($0.id) }) else {
            notificationPreviewModel.notificationGroups = []
            return
        }
        let (title, body): (String, String)
        switch source.id {
        case "com.tencent.qq":
            (title, body) = ("王同学", "周末一起打球吗？")
        case "com.apple.mail":
            (title, body) = ("项目评审", "明天下午三点，记得带上最新稿")
        default:
            (title, body) = ("李雷", "文档我看完了，晚点给你反馈")
        }
        let sample = IslandMessage(
            id: -1,
            bundleID: source.id,
            appName: source.name,
            title: title,
            body: body
        )
        notificationPreviewModel.notificationGroups = [
            IslandNotificationGroup(bundleID: sample.bundleID, appName: sample.appName, messages: [sample])
        ]
    }

    func discardAppearanceDraft() {
        appearanceDraft = IslandAppearanceSettings.shared.current
        openFontMenu = nil
        hoveredFontID = nil
        isAdjustingFontScale = false
    }
}

/// 灵动岛控制中心：以 800×1000 为设计基准的竖向独立窗口，默认等比缩到 720×900。
/// 窗口保持 4:5 比例，拖动边缘时整块界面连同文字与图标一起缩放。
/// 当前只搭框架，右侧留给后续各分区的设置内容。
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    static let designSize = NSSize(width: 800, height: 1000)
    static let defaultSize = NSSize(width: 720, height: 900)
    static let minimumSize = NSSize(width: 560, height: 700)
    /// 与设计稿 `--window-radius` 同一基准；默认打开时按 90% 缩放为 12.6pt。
    static let designCornerRadius: CGFloat = 14

    let window: NSWindow
    private let state: SettingsWindowState
    private var powerObserver: AnyCancellable?

    private override init() {
        let state = SettingsWindowState()
        let rect = NSRect(origin: .zero, size: Self.defaultSize)
        let window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "灵动岛设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // 功能页胶囊是窗口内拖动。开着背景拖窗时，按下胶囊就会把整窗拖走。
        window.isMovableByWindowBackground = false
        // 由内容层裁出不透明度与圆角，窗口本身保持透明以便使用设计稿的圆角半径。
        window.isOpaque = false
        window.backgroundColor = .clear
        window.tabbingMode = .disallowed
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .documentWindow
        // 省电模式使用专属的深色石墨界面；普通模式保持原本的浅色设计。
        let lowPower = PowerService.shared.isLowPowerMode
        window.appearance = NSAppearance(named: lowPower ? .darkAqua : .aqua)

        // 用普通 NSView 兜住 hosting view：否则 NSHostingView 会按 SwiftUI 的理想尺寸反向撑大窗口。
        let container = NSView(frame: NSRect(origin: .zero, size: Self.defaultSize))
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        container.layer?.backgroundColor = (lowPower ? SettingsPalette.darkWindowBackground : NSColor.white).cgColor
        container.layer?.masksToBounds = true
        container.layer?.cornerRadius = Self.designCornerRadius * (Self.defaultSize.width / Self.designSize.width)
        let host = NSHostingView(rootView: SettingsWindowRootView(state: state))
        host.sizingOptions = []
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        window.contentView = container
        // 以设计尺寸为比例基准，默认打开时缩小到 90%。
        window.setFrame(NSRect(origin: .zero, size: Self.defaultSize), display: false)
        window.aspectRatio = Self.designSize
        window.minSize = Self.minimumSize
        self.window = window
        self.state = state
        super.init()
        window.delegate = self
        powerObserver = PowerService.shared.$isLowPowerMode
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] lowPower in
                self?.applyPowerAppearance(lowPower)
            }
    }

    private func applyPowerAppearance(_ lowPower: Bool) {
        window.appearance = NSAppearance(named: lowPower ? .darkAqua : .aqua)
        window.contentView?.layer?.backgroundColor = (lowPower ? SettingsPalette.darkWindowBackground : NSColor.white).cgColor
    }

    /// 整块界面等比缩放时，窗口外轮廓也保持与设计稿相同的圆角比例。
    private func updateWindowCornerRadius() {
        let scale = window.frame.width / Self.designSize.width
        window.contentView?.layer?.cornerRadius = Self.designCornerRadius * scale
        window.invalidateShadow()
    }

    func windowDidResize(_ notification: Notification) {
        updateWindowCornerRadius()
    }

    /// 点击岛上的设置键时调用：像普通桌面软件一样激活并打开设置窗口。
    /// 岛平时是 accessory（无 Dock 图标）；设置打开期间切到 regular，关窗后恢复。
    func show() {
        state.openFontMenu = nil
        state.hoveredFontID = nil
        state.isAdjustingFontScale = false
        state.featureDrag.cancel(settings: NavigationSettings.shared)
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        centerInVisibleScreen()
        window.makeKeyAndOrderFront(nil)
    }

    /// 在菜单栏与 Dock 之间的可见区域居中，避免沿用系统旧坐标偏上。
    private func centerInVisibleScreen() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let size = window.frame.size
        let origin = NSPoint(
            x: (visible.midX - size.width / 2).rounded(),
            y: (visible.minY + (visible.height - size.height) / 2).rounded()
        )
        window.setFrameOrigin(origin)
    }

    func windowWillClose(_ notification: Notification) {
        state.discardAppearanceDraft()
        state.featureDrag.cancel(settings: NavigationSettings.shared)
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

private struct SettingsWindowRootView: View {
    @ObservedObject var state: SettingsWindowState
    @ObservedObject private var appearance = IslandAppearanceSettings.shared
    @ObservedObject private var power = PowerService.shared

    var body: some View {
        GeometryReader { proxy in
            let design = SettingsWindowController.designSize
            let scale = min(proxy.size.width / design.width, proxy.size.height / design.height)

            baseLayout
                .frame(width: design.width, height: design.height)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: design.width * scale, height: design.height * scale, alignment: .topLeading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(SettingsPalette.surface)
        .environment(\.colorScheme, power.isLowPowerMode ? .dark : .light)
        .ignoresSafeArea()
    }

    /// 800×1000 的原始设计布局；窗口尺寸变化只改变外层统一缩放。
    private var baseLayout: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 260)

            Rectangle()
                .fill(SettingsPalette.divider)
                .frame(width: 1)
                .ignoresSafeArea()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(SettingsPalette.surface)
        }
        .frame(width: SettingsWindowController.designSize.width,
               height: SettingsWindowController.designSize.height)
        .background(SettingsPalette.surface)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(IslandSettingsSection.allCases) { section in
                SettingsSidebarRow(
                    section: section,
                    isSelected: state.selection == section,
                    hovering: state.hovered == section
                ) {
                    state.selection = section
                } onHover: { hovering in
                    if hovering {
                        state.hovered = section
                    } else if state.hovered == section {
                        state.hovered = nil
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, 54)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SettingsPalette.sidebar)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(state.selection.title)
                .font(.system(size: 36, weight: .bold))
                .tracking(-0.5)
                .foregroundStyle(SettingsPalette.text)
                .padding(.leading, 44)
                .padding(.top, 52)
            if state.selection == .appearance {
                AppearanceSettingsPane(state: state)
                    .padding(.top, 22)
            } else if state.selection == .features {
                FeaturesSettingsPane(
                    drag: state.featureDrag,
                    settings: NavigationSettings.shared,
                    islandModel: state.islandModel
                )
                .padding(.top, 22)
            } else {
                NotificationSettingsPane(state: state)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct SettingsSidebarRow: View {
    let section: IslandSettingsSection
    let isSelected: Bool
    let hovering: Bool
    let action: () -> Void
    let onHover: (Bool) -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: section.symbol)
                    .font(.system(size: 18.5, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(SettingsPalette.icon)
                    .frame(width: 20, height: 20)
                Text(section.title)
                    .font(.system(size: 17.5, weight: isSelected ? .bold : .semibold))
                    .foregroundStyle(SettingsPalette.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(rowFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover(perform: onHover)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var rowFill: Color {
        if isSelected { return SettingsPalette.rowSelected }
        if hovering { return SettingsPalette.rowHover }
        return .clear
    }
}

/// 设置窗专用配色：普通模式沿用设计稿的浅色 token；省电模式切换为独立的深色石墨色板。
/// 使用动态 NSColor，由窗口外观和环境 colorScheme 驱动，不修改灵动岛自己的主题或已保存偏好。
enum SettingsPalette {
    static let darkWindowBackground = NSColor(srgbRed: 0.102, green: 0.106, blue: 0.122, alpha: 1)

    private static func color(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    static let surface = color(rgb(1, 1, 1), rgb(0.102, 0.106, 0.122))
    static let sidebar = color(rgb(0.933, 0.933, 0.933), rgb(0.133, 0.137, 0.157))
    static let divider = color(rgb(0.835, 0.835, 0.835), rgb(1, 1, 1, 0.10))
    static let text = color(.black, rgb(0.957, 0.961, 0.976))
    static let icon = color(rgb(0, 0.478, 1), rgb(0.20, 0.60, 1))
    static let rowSelected = color(rgb(0.843, 0.847, 0.839), rgb(1, 1, 1, 0.13))
    static let rowHover = color(rgb(0, 0, 0, 0.045), rgb(1, 1, 1, 0.07))
    static let secondaryText = color(rgb(0, 0, 0, 0.62), rgb(1, 1, 1, 0.68))
    static let tertiaryText = color(rgb(0, 0, 0, 0.56), rgb(1, 1, 1, 0.48))
    static let accent = color(rgb(0, 0.478, 1), rgb(0.10, 0.56, 1))
    static let accentText = color(rgb(0, 0.40, 0.80), rgb(0.39, 0.72, 1))
    static let cardFill = color(rgb(0.972, 0.972, 0.978), rgb(0.153, 0.157, 0.180))
    static let cardBorder = color(rgb(0, 0, 0, 0.10), rgb(1, 1, 1, 0.11))
    static let elevatedFill = color(rgb(1, 1, 1), rgb(0.137, 0.141, 0.165))
    static let controlFill = color(rgb(1, 1, 1), rgb(0.212, 0.216, 0.243))
    static let controlHover = color(rgb(1, 1, 1), rgb(0.245, 0.250, 0.280))
    static let controlBorder = color(rgb(0, 0, 0, 0.14), rgb(1, 1, 1, 0.16))
    static let switchTrackOff = color(rgb(0.82, 0.82, 0.84), rgb(0.30, 0.31, 0.35))
    static let switchKnob = color(rgb(1, 1, 1), rgb(0.94, 0.95, 0.98))
    static let track = color(rgb(0.82, 0.82, 0.84), rgb(0.28, 0.29, 0.33))
    static let tick = color(rgb(0, 0, 0, 0.16), rgb(1, 1, 1, 0.24))
    static let tickStrong = color(rgb(0, 0, 0, 0.48), rgb(1, 1, 1, 0.62))
    static let knobBorder = color(rgb(0.78, 0.78, 0.80), rgb(1, 1, 1, 0.24))
    static let placeholderFill = color(rgb(1, 1, 1, 0.38), rgb(1, 1, 1, 0.065))
    static let placeholderBorder = color(rgb(0, 0, 0, 0.115), rgb(1, 1, 1, 0.20))
    static let secondaryButtonFill = color(rgb(0, 0, 0, 0.065), rgb(1, 1, 1, 0.10))
    static let disabledFill = color(rgb(0.78, 0.78, 0.80), rgb(0.24, 0.25, 0.29))
    static let error = color(rgb(0.702, 0.149, 0.118), rgb(1.0, 0.48, 0.45))
    static let shadow = color(rgb(0, 0, 0, 0.17), rgb(0, 0, 0, 0.42))
    static let hairlineShadow = color(rgb(0, 0, 0, 0.06), rgb(0, 0, 0, 0.28))
}
