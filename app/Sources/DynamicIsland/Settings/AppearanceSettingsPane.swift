import SwiftUI

/// 当前展开的字体下拉菜单。菜单状态放在窗口状态里，兼容命令行 SwiftUI 宏插件不完整的环境。
enum IslandFontMenuKind: Equatable {
    case chinese
    case english
    case notesChinese
    case notesEnglish
}

/// 外观页：草稿只在右侧预览和设置窗内生效，保存后才写回真实灵动岛。
struct AppearanceSettingsPane: View {
    @ObservedObject var state: SettingsWindowState
    @ObservedObject private var appearance = IslandAppearanceSettings.shared
    @ObservedObject private var media = MediaController.shared
    @ObservedObject private var lyrics = LyricsEngine.shared
    @ObservedObject private var power = PowerService.shared

    private var draft: IslandAppearanceSnapshot {
        state.appearanceDraft
    }

    private var normalizedDraft: IslandAppearanceSnapshot {
        draft.clamped
    }

    private var isDirty: Bool {
        normalizedDraft != appearance.current
    }

    private var chineseEntries: [FontMenuEntry] {
        IslandChineseFont.available.map { choice in
            FontMenuEntry(
                id: choice.rawValue,
                title: choice.title,
                font: chineseSampleFont(choice, size: 19, weight: .medium)
            )
        }
    }

    private var englishEntries: [FontMenuEntry] {
        IslandEnglishFont.available.map { choice in
            FontMenuEntry(
                id: choice.rawValue,
                title: choice.title,
                font: englishSampleFont(choice, size: 19, weight: .medium)
            )
        }
    }

    private var notesChineseEntries: [FontMenuEntry] {
        IslandChineseFont.available.map { choice in
            FontMenuEntry(
                id: choice.rawValue,
                title: choice.title,
                font: chineseSampleFont(choice, size: 17, weight: .medium)
            )
        }
    }

    private var notesEnglishEntries: [FontMenuEntry] {
        IslandEnglishFont.available.map { choice in
            FontMenuEntry(
                id: choice.rawValue,
                title: choice.title,
                font: englishSampleFont(choice, size: 17, weight: .medium)
            )
        }
    }

    var body: some View {
        // 设置控件立即切换；颜色过渡只在预览岛内部完成，避免整页变暗或闪动。
        VStack(alignment: .leading, spacing: 0) {
            previewHeader
            previewStage
                .padding(.top, 8)

            sectionLabel("界面")
                .padding(.top, 22)

            HStack(spacing: 9) {
                ForEach(IslandUIStyle.allCases) { style in
                    StyleOptionRow(
                        style: style,
                        isSelected: draft.uiStyle == style
                    ) {
                        state.openFontMenu = nil
                        state.hoveredFontID = nil
                        state.appearanceDraft.uiStyle = style
                    }
                }
            }
            .padding(.top, 9)

            if draft.uiStyle == .liquidGlass {
                sectionLabel("玻璃色彩")
                    .padding(.top, 16)

                HStack(spacing: 4) {
                    ForEach(IslandGlassTint.allCases) { tint in
                        GlassTintOption(
                            tint: tint,
                            isSelected: draft.glassTint == tint
                        ) {
                            state.openFontMenu = nil
                            state.hoveredFontID = nil
                            state.appearanceDraft.glassTint = tint
                        }
                    }
                }
                .padding(.top, 6)

                GlassOptionToggleRow(
                    title: "背景流动",
                    isOn: draft.backgroundMotion && !power.isLowPowerMode,
                    isEnabled: !power.isLowPowerMode
                ) {
                    state.openFontMenu = nil
                    state.hoveredFontID = nil
                    state.appearanceDraft.backgroundMotion.toggle()
                }
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(SettingsPalette.cardBorder)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
                .padding(.top, 8)
            }

            sectionLabel("中文字体")
                .padding(.top, draft.uiStyle == .liquidGlass ? 14 : 20)

            FontMenuPopup(
                state: state,
                entries: chineseEntries,
                selectedID: draft.chineseFont.rawValue,
                selectedTitle: draft.chineseFont.title,
                selectedFont: chineseSampleFont(draft.chineseFont, size: 20, weight: .semibold),
                isOpen: state.openFontMenu == .chinese
            ) {
                state.hoveredFontID = nil
                state.openFontMenu = state.openFontMenu == .chinese ? nil : .chinese
            } onSelect: { entry in
                if let choice = IslandChineseFont(rawValue: entry.id) {
                    state.appearanceDraft.chineseFont = choice
                }
                state.hoveredFontID = nil
                state.openFontMenu = nil
            }
            .padding(.top, 8)

            sectionLabel("英文字体")
                .padding(.top, draft.uiStyle == .liquidGlass ? 14 : 16)

            FontMenuPopup(
                state: state,
                entries: englishEntries,
                selectedID: draft.englishFont.rawValue,
                selectedTitle: draft.englishFont.title,
                selectedFont: englishSampleFont(draft.englishFont, size: 20, weight: .semibold),
                isOpen: state.openFontMenu == .english
            ) {
                state.hoveredFontID = nil
                state.openFontMenu = state.openFontMenu == .english ? nil : .english
            } onSelect: { entry in
                if let choice = IslandEnglishFont(rawValue: entry.id) {
                    state.appearanceDraft.englishFont = choice
                }
                state.hoveredFontID = nil
                state.openFontMenu = nil
            }
            .padding(.top, 8)

            // 备忘录专用字体：与全局中英文字体互不影响，两项并排放在英文字体下方。
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("备忘录中文字体")
                    FontMenuPopup(
                        state: state,
                        entries: notesChineseEntries,
                        selectedID: draft.notesChineseFont.rawValue,
                        selectedTitle: draft.notesChineseFont.title,
                        selectedFont: chineseSampleFont(draft.notesChineseFont, size: 18, weight: .semibold),
                        isOpen: state.openFontMenu == .notesChinese,
                        menuWidth: 219,
                        opensUpward: true,
                        fieldHeight: 44
                    ) {
                        state.hoveredFontID = nil
                        state.openFontMenu = state.openFontMenu == .notesChinese ? nil : .notesChinese
                    } onSelect: { entry in
                        if let choice = IslandChineseFont(rawValue: entry.id) {
                            state.appearanceDraft.notesChineseFont = choice
                        }
                        state.hoveredFontID = nil
                        state.openFontMenu = nil
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 6) {
                    sectionLabel("备忘录英文字体")
                    FontMenuPopup(
                        state: state,
                        entries: notesEnglishEntries,
                        selectedID: draft.notesEnglishFont.rawValue,
                        selectedTitle: draft.notesEnglishFont.title,
                        selectedFont: englishSampleFont(draft.notesEnglishFont, size: 18, weight: .semibold),
                        isOpen: state.openFontMenu == .notesEnglish,
                        menuWidth: 219,
                        opensUpward: true,
                        fieldHeight: 44
                    ) {
                        state.hoveredFontID = nil
                        state.openFontMenu = state.openFontMenu == .notesEnglish ? nil : .notesEnglish
                    } onSelect: { entry in
                        if let choice = IslandEnglishFont(rawValue: entry.id) {
                            state.appearanceDraft.notesEnglishFont = choice
                        }
                        state.hoveredFontID = nil
                        state.openFontMenu = nil
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, draft.uiStyle == .liquidGlass ? 12 : 16)

            sizeHeader
                .padding(.top, draft.uiStyle == .liquidGlass ? 14 : 20)

            sizeSlider
                .padding(.top, 8)

            Spacer(minLength: 8)
            actionBar
        }
        .padding(.leading, 44)
        .padding(.trailing, 44)
        .padding(.bottom, 38)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var previewHeader: some View {
        HStack {
            sectionLabel("预览")
            Spacer(minLength: 0)
            if normalizedDraft != .standard {
                Button("恢复默认") {
                    state.openFontMenu = nil
                    state.hoveredFontID = nil
                    state.isAdjustingFontScale = false
                    withAnimation(.easeOut(duration: 0.16)) {
                        state.appearanceDraft = .standard
                    }
                }
                .buttonStyle(AppearanceResetLinkStyle())
                .accessibilityHint("恢复默认的外观设置")
            }
        }
        .frame(height: 16)
    }

    /// 不再套灰色预置卡片：只留一块与真实展开岛同样的黑色圆角预览。
    private var previewStage: some View {
        IslandLivePreview(
            model: state.previewModel,
            motion: state.previewMotion,
            media: media,
            lyrics: lyrics
        )
        .environment(\.islandAppearance, normalizedDraft)
        .frame(width: 460, height: 163.5)
        .scaleEffect(451.0 / 460.0)
        .frame(width: 451, height: 164)
    }

    private func chineseSampleFont(_ choice: IslandChineseFont, size: CGFloat, weight: Font.Weight) -> Font {
        if choice == .pingFang {
            return .system(size: size, weight: weight)
        }
        guard let family = choice.familyNames.first else {
            return .system(size: size, weight: weight)
        }
        return .custom(family, fixedSize: size).weight(weight)
    }

    private func englishSampleFont(_ choice: IslandEnglishFont, size: CGFloat, weight: Font.Weight) -> Font {
        switch choice {
        case .sfPro:
            return .system(size: size, weight: weight)
        case .newYork:
            return .system(size: size, weight: weight, design: .serif)
        default:
            guard let family = choice.familyName else {
                return .system(size: size, weight: weight)
            }
            return .custom(family, fixedSize: size).weight(weight)
        }
    }

    private var sizeHeader: some View {
        HStack {
            sectionLabel("字号")
            Spacer()
            Text("\(Int((normalizedDraft.fontScale * 100).rounded()))%")
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(isDirty ? SettingsPalette.accent : SettingsPalette.secondaryText)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.12), value: normalizedDraft.fontScale)
        }
    }

    private var sizeSlider: some View {
        HStack(spacing: 13) {
            Text("A")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SettingsPalette.secondaryText)
                .frame(width: 16)
            FontScaleSlider(state: state)
            Text("A")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(SettingsPalette.secondaryText)
                .frame(width: 18)
        }
        .padding(.horizontal, 2)
        .frame(height: 52)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SettingsPalette.cardBorder)
                .frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SettingsPalette.accent)
                .frame(height: 2)
                .opacity(state.isAdjustingFontScale ? 1 : 0)
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            if isDirty {
                Button("取消") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        state.discardAppearanceDraft()
                    }
                }
                .buttonStyle(SettingsActionButtonStyle(kind: .secondary))
                .transition(.opacity)
            }
            Button("保存") {
                let clean = normalizedDraft
                state.openFontMenu = nil
                state.hoveredFontID = nil
                state.isAdjustingFontScale = false
                appearance.save(clean)
                state.appearanceDraft = clean
            }
            .buttonStyle(SettingsActionButtonStyle(kind: .primary))
            .disabled(!isDirty)
        }
        .animation(.easeOut(duration: 0.14), value: isDirty)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(SettingsPalette.secondaryText)
    }
}

/// 玻璃色彩的动态背景开关：只留标题和墨滴开关，整行可点。
private struct GlassOptionToggleRow: View {
    let title: String
    let isOn: Bool
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SettingsPalette.text)
                Spacer(minLength: 8)
                InkSwitch(
                    isOn: isOn,
                    accent: SettingsPalette.accent,
                    surface: SettingsPalette.switchKnob,
                    ink: SettingsPalette.accent
                )
                .frame(width: 46, height: 25)
                .allowsHitTesting(false)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.56)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "开启" : "关闭")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(!isEnabled ? "省电模式下已强制关闭" : isOn ? "点按关闭" : "点按开启")
    }
}

private struct AppearanceResetLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(SettingsPalette.accentText)
            .underline(configuration.isPressed)
            .opacity(configuration.isPressed ? 0.68 : 1)
            .contentShape(Rectangle())
    }
}

private struct FontMenuEntry: Identifiable {
    let id: String
    let title: String
    let font: Font
}

/// 单行选择框 + 自上而下的字体菜单。和设计稿一样，一次只展开中文或英文其中一列。
private struct FontMenuPopup: View {
    @ObservedObject var state: SettingsWindowState
    let entries: [FontMenuEntry]
    let selectedID: String
    let selectedTitle: String
    let selectedFont: Font
    let isOpen: Bool
    var menuWidth: CGFloat = 451
    var opensUpward: Bool = false
    var fieldHeight: CGFloat = 48
    let onToggle: () -> Void
    let onSelect: (FontMenuEntry) -> Void

    private var menuHeight: CGFloat {
        min(CGFloat(entries.count) * 34 + 12, 340)
    }

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 10) {
                Text(selectedTitle)
                    .font(selectedFont)
                    .foregroundStyle(SettingsPalette.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SettingsPalette.secondaryText)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 2)
            .frame(height: fieldHeight)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(SettingsPalette.cardBorder)
                    .frame(height: 1)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(SettingsPalette.accent)
                    .frame(height: 2)
                    .opacity(isOpen ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.14), value: isOpen)
        .overlay(alignment: opensUpward ? .bottomLeading : .topLeading) {
            if isOpen {
                if opensUpward {
                    menu.padding(.bottom, fieldHeight + 6)
                } else {
                    menu.padding(.top, fieldHeight + 6)
                }
            }
        }
        .zIndex(isOpen ? 50 : 0)
        .accessibilityLabel(selectedTitle)
        .accessibilityHint(isOpen ? "字体列表已展开" : "展开字体列表")
    }

    private var menu: some View {
        ScrollView(.vertical, showsIndicators: entries.count > 9) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    let selected = entry.id == selectedID
                    let hovered = state.hoveredFontID == entry.id
                    Button {
                        onSelect(entry)
                    } label: {
                        HStack(spacing: 8) {
                            Text(entry.title)
                                .font(entry.font)
                                .foregroundStyle(SettingsPalette.text)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(SettingsPalette.accent)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(
                            Rectangle()
                                .fill(rowFill(selected: selected, hovered: hovered))
                        )
                        .contentShape(Rectangle())
                    }
                    // 行内高亮完全由 hover / selected 两个稳定状态决定；
                    // 不使用按下的灰色 ButtonStyle，也不给收起过程加淡出，
                    // 否则鼠标松开时灰色按压块会在菜单背后残留一帧。
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside {
                            state.hoveredFontID = entry.id
                        } else if state.hoveredFontID == entry.id {
                            state.hoveredFontID = nil
                        }
                    }
                    .accessibilityLabel(entry.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(6)
        }
        .frame(width: menuWidth, height: menuHeight)
        .background(Rectangle().fill(SettingsPalette.elevatedFill))
        .overlay(Rectangle().strokeBorder(SettingsPalette.cardBorder, lineWidth: 1))
        .shadow(color: SettingsPalette.shadow, radius: 18, x: 0, y: 10)
        .shadow(color: SettingsPalette.hairlineShadow, radius: 3, x: 0, y: 2)
    }

    private func rowFill(selected: Bool, hovered: Bool) -> Color {
        if selected {
            return SettingsPalette.accent.opacity(hovered ? 0.16 : 0.105)
        }
        return hovered ? SettingsPalette.rowHover : Color.clear
    }
}

/// 与设计稿一致的自绘字号滑杆：静止是白色竖向滑块；按住拖动时变蓝、横向挤压，
/// 松手后用轻弹簧回弹。填充进度只在拖动过程中出现，静止时不显示蓝条。
private struct FontScaleSlider: View {
    @ObservedObject var state: SettingsWindowState

    private var position: CGFloat {
        let raw = (state.appearanceDraft.fontScale - 0.80) / 0.45
        return CGFloat(min(1, max(0, raw)))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let active = state.isAdjustingFontScale
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(SettingsPalette.track)
                    .frame(width: width, height: 4)
                Capsule(style: .continuous)
                    .fill(SettingsPalette.accent)
                    .frame(width: width * position, height: 4)
                    .opacity(active ? 1 : 0)
                ForEach(0..<10, id: \.self) { index in
                    let fraction = CGFloat(index) / 9
                    let isReference = index == 4
                    Rectangle()
                        .fill(isReference ? SettingsPalette.tickStrong : SettingsPalette.tick)
                        .frame(width: 1, height: isReference ? 13 : 8)
                        .offset(x: width * fraction - 0.5)
                }
                RoundedRectangle(cornerRadius: active ? 8 : 7, style: .continuous)
                    .fill(active ? SettingsPalette.accent : SettingsPalette.switchKnob)
                    .frame(width: active ? 24 : 14, height: active ? 16 : 22)
                    .overlay(
                        RoundedRectangle(cornerRadius: active ? 8 : 7, style: .continuous)
                            .strokeBorder(
                                active ? SettingsPalette.accent : SettingsPalette.knobBorder,
                                lineWidth: 1
                            )
                    )
                    .shadow(
                        color: active ? SettingsPalette.accent.opacity(0.28) : SettingsPalette.rowHover,
                        radius: active ? 6 : 2,
                        x: 0,
                        y: active ? 2 : 1
                    )
                    .offset(x: width * position - (active ? 12 : 7))
                    .animation(.spring(response: 0.28, dampingFraction: 0.6), value: active)
            }
            .frame(width: width, height: 32)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !state.isAdjustingFontScale {
                            withAnimation(.easeOut(duration: 0.08)) {
                                state.isAdjustingFontScale = true
                            }
                        }
                        state.openFontMenu = nil
                        state.hoveredFontID = nil
                        let ratio = min(1, max(0, value.location.x / max(1, width)))
                        let stepped = min(125, max(80, Int((80 + ratio * 45) / 5 + 0.5) * 5))
                        let next = Double(stepped) / 100
                        if state.appearanceDraft.fontScale != next {
                            state.appearanceDraft.fontScale = next
                        }
                    }
                    .onEnded { _ in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.62)) {
                            state.isAdjustingFontScale = false
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("全局字号")
            .accessibilityValue("\(Int((state.appearanceDraft.fontScale * 100).rounded()))%")
            .accessibilityAdjustableAction { direction in
                let current = Int((state.appearanceDraft.fontScale * 100).rounded())
                let delta: Int
                switch direction {
                case .increment: delta = 5
                case .decrement: delta = -5
                @unknown default: return
                }
                let next = min(125, max(80, current + delta))
                state.appearanceDraft.fontScale = Double(next) / 100
            }
        }
        .frame(height: 32)
    }
}

/// 直接复用真实展开岛的语义视图：封面、标题、歌词、时间会跟随草稿字体和字号变化。
private struct IslandLivePreview: View {
    @ObservedObject var model: IslandViewModel
    @ObservedObject var motion: IslandTransitionDriver
    @ObservedObject var media: MediaController
    @ObservedObject var lyrics: LyricsEngine
    @ObservedObject private var power = PowerService.shared
    @Environment(\.islandAppearance) private var appearance
    private let sampleMedia = MediaController.makePreview()
    private let sampleLyrics = LyricsEngine.makePreview()

    private var displayMedia: MediaController {
        media.nowPlaying.hasTrack ? media : sampleMedia
    }

    private var displayLyrics: LyricsEngine {
        media.nowPlaying.hasTrack ? lyrics : sampleLyrics
    }

    var body: some View {
        let shape = IslandSurfaceShape(
            bottomRadius: IslandMetrics.expandedCorner,
            surfaceBleed: IslandMetrics.surfaceBleed
        )
        let dynamicRecipe: GlassTintRecipe? = appearance.followsMediaArtwork
            ? displayMedia.glassRecipe
            : nil
        ZStack(alignment: .top) {
            // 预览岛固定保留纯黑底，只让上方玻璃层渐显 / 渐隐。
            // 调色只发生在岛内，不淡出整页控件，也不改变预览的位置与大小。
            ZStack(alignment: .top) {
                shape
                    .fill(Color.black)
                    .frame(width: 460, height: 163.5)

                LiquidGlassBackdrop(
                    tint: appearance.glassTint,
                    recipe: dynamicRecipe,
                    topInset: 37.5,
                    reveal: appearance.usesLiquidGlass ? 1 : 0,
                    animated: appearance.backgroundMotion && !power.isLowPowerMode
                )
                .animation(IslandUIStyleTransition.animation, value: appearance.usesLiquidGlass)
                .frame(width: 460, height: 163.5)
                .clipShape(shape)
                .overlay {
                    LiquidGlassRim(
                        shape: shape,
                        tint: appearance.glassTint,
                        recipe: dynamicRecipe,
                        topInset: 37.5,
                        reveal: appearance.usesLiquidGlass ? 1 : 0
                    )
                    .animation(IslandUIStyleTransition.animation, value: appearance.usesLiquidGlass)
                    .frame(width: 460, height: 163.5)
                }
            }

            ExpandedIslandView(
                media: displayMedia,
                lyrics: displayLyrics,
                model: model,
                topInset: 37.5
            )
            .frame(width: IslandMetrics.expandedWidth, height: 163.5, alignment: .top)

            if !IslandFlags.emptyPreview {
                IslandHeroView(
                    track: displayMedia.nowPlaying,
                    accent: displayMedia.accent,
                    motion: motion,
                    topInset: 37.5,
                    notchWidth: 208,
                    hostWidth: 460,
                    surfaceInset: IslandMetrics.surfaceBleed
                )
            }
        }
        .frame(width: 460, height: 163.5, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 界面样式选项直接用平铺行与底部细线区分，不再套圆角卡片。
private struct StyleOptionRow: View {
    let style: IslandUIStyle
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(style == .black ? Color.black : SettingsPalette.cardFill.opacity(0.01))
                    if style == .black {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.16))
                            .frame(width: 24, height: 8)
                    } else {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.72, green: 0.86, blue: 1.0),
                                        Color(red: 0.39, green: 0.42, blue: 0.78),
                                        Color(red: 0.51, green: 0.82, blue: 0.89),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .strokeBorder(.white.opacity(0.82), lineWidth: 0.8)
                            )
                            .shadow(color: Color(red: 0.35, green: 0.50, blue: 0.86).opacity(0.24), radius: 3, y: 1)
                    }
                }
                .frame(width: 34, height: 34)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(style == .black ? Color.clear : SettingsPalette.cardBorder, lineWidth: 1)
                )

                Text(style.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isSelected ? SettingsPalette.text : SettingsPalette.secondaryText)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(SettingsPalette.accent)
                }
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(SettingsPalette.cardBorder)
                    .frame(height: 1)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(SettingsPalette.accent)
                    .frame(height: 2)
                    .opacity(isSelected ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.14), value: isSelected)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct GlassTintOption: View {
    let tint: IslandGlassTint
    let isSelected: Bool
    let action: () -> Void

    private var colors: GlassTintRecipe { tint.recipe }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if tint == .mediaArtwork {
                        MediaTintSwatch()
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .black, location: 0),
                                            .init(color: .black, location: 0.30),
                                            .init(color: colors.body, location: 0.66),
                                            .init(color: colors.glow.opacity(0.90), location: 1),
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                            Ellipse()
                                .fill(colors.light.opacity(0.34))
                                .frame(width: 25, height: 12)
                                .blur(radius: 5)
                                .offset(x: 4, y: 6)
                        }
                    }
                }
                .frame(width: 42, height: 27)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            isSelected ? SettingsPalette.accent : Color.white.opacity(0.14),
                            lineWidth: isSelected ? 1.5 : 0.6
                        )
                        .padding(isSelected ? -1.5 : 0)
                )

                Text(tint.title)
                    .font(.system(size: 11.2, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? SettingsPalette.accent : SettingsPalette.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .padding(.horizontal, 2)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.14), value: isSelected)
        .accessibilityLabel(tint.accessibilityTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 「随媒体」色卡的小样：暖橙、珊瑚、莓红与琥珀在黑色上方交融成彩色流体。
private struct MediaTintSwatch: View {
    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: Color(.sRGB, red: 0.16, green: 0.08, blue: 0.16), location: 0.42),
                        .init(color: Color(.sRGB, red: 0.34, green: 0.14, blue: 0.17), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Ellipse()
                    .fill(Color(.sRGB, red: 0.94, green: 0.31, blue: 0.55))
                    .frame(width: w * 0.64, height: h * 0.78)
                    .blur(radius: 4.5)
                    .offset(x: w * 0.17, y: -h * 0.02)
                Ellipse()
                    .fill(Color(.sRGB, red: 1.0, green: 0.41, blue: 0.33))
                    .frame(width: w * 0.56, height: h * 0.66)
                    .blur(radius: 4)
                    .offset(x: w * 0.09, y: h * 0.19)
                Ellipse()
                    .fill(Color(.sRGB, red: 1.0, green: 0.66, blue: 0.29))
                    .frame(width: w * 0.50, height: h * 0.58)
                    .blur(radius: 4)
                    .offset(x: -w * 0.18, y: h * 0.17)
                Ellipse()
                    .fill(Color(.sRGB, red: 1.0, green: 0.82, blue: 0.48))
                    .frame(width: w * 0.34, height: h * 0.46)
                    .blur(radius: 4)
                    .offset(x: w * 0.24, y: h * 0.22)
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(0.72), location: 0.22),
                        .init(color: .clear, location: 0.52),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }
}

private struct SettingsActionButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    let kind: Kind
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(kind == .primary ? Color.white : SettingsPalette.text)
            .frame(width: 86, height: 36)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(background)
            )
            .opacity(configuration.isPressed ? 0.76 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var background: Color {
        if kind == .primary {
            return isEnabled ? SettingsPalette.accent : SettingsPalette.disabledFill
        }
        return SettingsPalette.secondaryButtonFill
    }
}
