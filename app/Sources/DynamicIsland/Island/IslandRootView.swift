import SwiftUI

struct IslandRootView: View {
    @ObservedObject var media: MediaController
    @ObservedObject var lyrics: LyricsEngine
    @ObservedObject var model: IslandViewModel
    @ObservedObject var harness: HarnessService
    /// 展开 / 收起的单条进度时间轴，只往下传给 Hero 与展开内容容器，不在这里订阅。
    var motion: IslandTransitionDriver
    @ObservedObject private var power: PowerService = PowerService.shared
    @ObservedObject private var appearance = IslandAppearanceSettings.shared
    /// 导航里点隔空投送时执行（由窗口控制器接管，避免视图里塞 AppKit 逻辑）。
    var onAirdrop: () -> Void = {}
    /// 导航里点设置时执行。
    var onSettings: () -> Void = {}
    /// 顶栏固定锁定键：上锁 / 唤出解除锁定入口。
    var onToggleLock: () -> Void = {}

    /// 提示条占掉的高度：收起态时岛会临时长到 topInset + 56。
    private var noticeCenterY: CGFloat {
        model.expanded
            ? model.designTopInset + model.contentHeight / 2
            : model.designTopInset + 28
    }

    private var heroOpacity: Double {
        if model.notice != nil { return 0 }
        if model.notificationVisible { return 0 }
        return model.expanded && model.section != .media ? 0 : 1
    }

    /// 上沿保持贴屏的旧肩线，下面两个角用连续圆角；收起/展开半径不同。
    /// 普通与 AI 任务收起态共用随屏幕等比缩放的有效半径；提示条、展开态分别保留 26pt。
    private var surfaceCorner: CGFloat {
        if model.expanded { return IslandMetrics.expandedCorner }
        if model.notice == nil { return model.collapsedCornerRadius }
        return IslandMetrics.collapsedCorner
    }

    /// 收起态且 DSH 有任务在跑时，底部多出来的一行任务名与进度条。
    /// 多任务时显示控制器轮播到的那一条。
    private var collapsedTask: HarnessTask? {
        guard !model.expanded, model.notice == nil, !model.notificationVisible, model.showsCollapsedTasks, !power.showsCharging else { return nil }
        return model.displayedTask ?? harness.primaryRunning
    }

    /// 收起态任务条里的折叠虚影数量：主任务之外还在跑的任务。
    private var collapsedExtraCount: Int {
        guard !model.expanded, model.notice == nil, !model.notificationVisible, model.showsCollapsedTasks else { return 0 }
        return max(0, harness.tasks.filter { task in
            task.running && model.isTaskSourceEnabled(task.source.taskSourceID)
        }.count - 1)
    }

    /// 固定大窗口 PoC：收起态的岛体宽度（不含左右透明 bleed）。
    private var fixedCollapsedWidth: CGFloat {
        model.notice != nil
            ? IslandMetrics.expandedWidth
            : model.designNotchWidth + IslandMetrics.collapsedExtraWidth
    }

    /// 固定大窗口 PoC：收起态的可见高度，跟窗口控制器里的 targetFrame 一致。
    private var fixedCollapsedHeight: CGFloat {
        if model.notice != nil { return model.designTopInset + IslandMetrics.noticeHeight }
        if power.showsCharging { return model.designTopInset }
        if model.showsCollapsedTasks {
            let base = model.taskExtraCount > 0
                ? IslandMetrics.collapsedTaskStackHeight
                : IslandMetrics.collapsedTaskHeight
            return model.designTopInset + base - IslandMetrics.referenceBarHeight
        }
        return model.designTopInset
    }

    private var reduceMotion: Bool { LiquidGlassAccessibility.reduceMotion }

    var body: some View {
        ScaledCanvas(scale: model.screenScale) { geo in
            islandContent(geo: geo)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.expanded)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.dropActive)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78), value: model.notice)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.showsCollapsedTasks)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.taskExtraCount)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: model.displayedTask?.id)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: power.showsCharging)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.locked)
        .animation(
            IslandFlags.fixedPanel && !reduceMotion ? .easeInOut(duration: 0.24) : nil,
            value: model.contentHeight
        )
        .contextMenu {
            Button("退出灵动岛") { NSApp.terminate(nil) }
        }
        .environment(\.islandAppearance, appearance.current)
    }

    @ViewBuilder
    private func islandContent(geo: GeometryProxy) -> some View {
        let fullHeight = model.contentHeight + model.designTopInset
        if IslandFlags.fixedPanel {
            FixedPanelSurface(
                motion: motion,
                collapsedWidth: fixedCollapsedWidth,
                expandedWidth: IslandMetrics.expandedWidth,
                collapsedHeight: fixedCollapsedHeight,
                expandedHeight: fullHeight,
                bottomRadius: surfaceCorner,
                containerSize: geo.size
            ) {
                surfaceContent(geo: geo, fullHeight: fullHeight)
            }
        } else {
            surfaceContent(geo: geo, fullHeight: fullHeight)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                .clipShape(
                    IslandSurfaceShape(
                        bottomRadius: surfaceCorner,
                        surfaceBleed: IslandMetrics.surfaceBleed
                    )
                )
        }
    }

    @ViewBuilder
    private func surfaceContent(geo: GeometryProxy, fullHeight: CGFloat) -> some View {
            // AI 进度条（收起态任务条）固定纯黑，不跟随任何 UI 主题或流动背景。
            let glass = appearance.current.usesLiquidGlass && collapsedTask == nil
            let surfaceShape = IslandSurfaceShape(
                bottomRadius: surfaceCorner,
                surfaceBleed: IslandMetrics.surfaceBleed
            )
            let glassTint = appearance.current.glassTint
            // 「随媒体取色」覆盖液态玻璃的所有板块，而不只媒体与通知；暂停保留封面色。
            // 占位图、无封面或取色失败时回落到所选固定色卡（默认月白）。
            let mediaRecipe: GlassTintRecipe? = appearance.current.followsMediaArtwork
                && !power.showsCharging
                ? media.glassRecipe
                : nil
            // 充电时整块玻璃切到专属的青绿（或低电量黄 / 警示红）充能色，
            // 与普通主题页明显不同；拔线或 3 秒结束再淡回所选色卡或封面色。
            let chargingRecipe: GlassTintRecipe? = glass && model.expanded && power.showsCharging
                && !model.notificationVisible
                ? ChargingGlassStyle.recipe(for: power.levelColor)
                : nil
            let glassRecipe = chargingRecipe ?? mediaRecipe
            let glassAccent = (glassRecipe ?? glassTint.recipe).glow
            // 省电模式强制静止：保留玻璃配色与充电反馈，但不再让色雾流动。
            let glassMotion = appearance.current.backgroundMotion && !power.isLowPowerMode
            // 只有真正显示出来的展开态玻璃才驱动色雾。收起态、纯黑 UI、通知覆盖时
            // 隐藏层保持静态，避免后台按 24fps 反复重绘多层模糊却看不到任何变化。
            let glassOnScreen = glass && model.expanded && !model.notificationVisible
            let glassAnimating = glassOnScreen && !power.isLowPowerMode
                && (glassMotion || chargingRecipe != nil)
            ZStack(alignment: .top) {
                // 黑色底始终原位保留；切换 UI 时玻璃层在黑色上渐显或退去。
                // 这样主题是颜色平滑变换，不会让整岛或内容闪一下。
                ZStack {
                    // 黑色底由这里画：上沿旧肩线，下面两角连续圆角。
                    surfaceShape
                        .fill(Color.black)
                        .frame(width: geo.size.width, height: geo.size.height)

                    // 常驻图层用 opacity 过渡；条件插入的毛玻璃视图不会可靠播放消失动画。
                    LiquidGlassBackdrop(
                        tint: glassTint,
                        recipe: glassRecipe,
                        topInset: model.designTopInset,
                        reveal: glass ? 1 : 0,
                        animated: glassAnimating,
                        flowTempo: chargingRecipe == nil ? 1 : 1.85
                    )
                    .animation(.easeInOut(duration: chargingRecipe == nil ? 0.55 : 0.42), value: glassRecipe)
                    .animation(IslandUIStyleTransition.animation, value: glass)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipShape(surfaceShape)
                    .overlay {
                        LiquidGlassRim(
                            shape: surfaceShape,
                            tint: glassTint,
                            recipe: glassRecipe,
                            topInset: model.designTopInset,
                            reveal: glass ? 1 : 0
                        )
                        .animation(.easeInOut(duration: chargingRecipe == nil ? 0.55 : 0.42), value: glassRecipe)
                        .animation(IslandUIStyleTransition.animation, value: glass)
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
                .allowsHitTesting(false)

                // 常驻在视图树里并保持 opacity 0：第一次展开时不再新建整棵展开界面，
                // 避免起手那一帧因为 SwiftUI 同步布局而错过 vsync（实测首帧拖到 40–75ms）。
                ExpansionContainer(
                    motion: motion,
                    hidden: model.notice != nil || model.notificationVisible,
                    interactive: model.expanded
                ) {
                    ExpandedIslandView(
                        media: media,
                        lyrics: lyrics,
                        model: model,
                        topInset: model.designTopInset,
                        onAirdrop: onAirdrop,
                        onSettings: onSettings,
                        onToggleLock: onToggleLock
                    )
                    // 440 的展开宽度放在容器内部；容器本身跟随宿主宽度，
                    // 否则 ZStack 会被 440 撑宽，收起态的任务条、提示条等
                    // 都会按 440 排版后被 320 的岛裁掉两端。
                    .frame(width: IslandMetrics.expandedWidth, height: fullHeight, alignment: .top)
                }
                .frame(width: geo.size.width, height: fullHeight, alignment: .top)

                // 封面与音波只画一次：展开时在左列，收起时滑到刘海两侧的耳朵里。
                // 接入电源时让位给电池耳朵/充电面板，拔掉后自动恢复。
                if media.nowPlaying.hasTrack && !power.showsCharging && !model.notificationVisible && !IslandFlags.emptyPreview {
                    IslandHeroView(
                        track: media.nowPlaying,
                        accent: media.accent,
                        motion: motion,
                        topInset: model.designTopInset,
                        notchWidth: model.designNotchWidth,
                        hostWidth: geo.size.width,
                        surfaceInset: IslandMetrics.surfaceBleed,
                        hidesWave: model.locked && !model.expanded
                    )
                    // 展开在日历/天气/任务板块时左列被占，封面与音波先退场；提示条显示时也退场
                    .opacity(heroOpacity)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .animation(.easeOut(duration: 0.18), value: model.section)
                    .animation(.easeOut(duration: 0.2), value: media.nowPlaying.hasTrack)
                }

                // 锁定后的收起态：右耳的音波让位给锁形标记；充电时仍由充电动画接管。
                if model.locked && !model.expanded && model.notice == nil && !model.notificationVisible && !power.showsCharging {
                    let wing = IslandMetrics.collapsedExtraWidth / 2
                    let x = (geo.size.width + model.designNotchWidth + IslandMetrics.collapsedExtraWidth) / 2 - wing / 2
                    Image(systemName: "lock.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        // 实心锁标面积大，和歌词同为 RGB 235 时仍显白；用不透明的 0.82 灰（RGB 209）
                        // 再压暗一档，避免叠在浅灰圆底上被半透明混色提亮。
                        .foregroundStyle(Color(white: 0.82))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.11)))
                        // 与左耳封面同一垂直中心（封面收起态比音波中线上移 2.5pt）。
                        .position(x: x, y: model.designTopInset / 2 - 2.5)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                        .zIndex(6)
                }

                if power.showsCharging && !model.notificationVisible {
                    let transition = min(1, max(0, motion.progress))
                    let earOpacity = max(0, 1 - transition / 0.08)
                    ChargingEarsView(
                        topInset: model.designTopInset,
                        notchWidth: model.designNotchWidth,
                        hostWidth: geo.size.width
                    )
                    // 充电面板从 progress 0.08 后开始淡入；耳朵只占这以前的一小段，
                    // 在面板出现前就退净。这样既不留下旧耳朵残影遮挡面板，也没有空窗。
                    .opacity(earOpacity)
                    .animation(nil, value: model.expanded)
                    .transition(.identity)
                    .zIndex(4)
                }

                if let task = collapsedTask {
                    CollapsedTaskView(task: task, extraCount: collapsedExtraCount, topInset: model.designTopInset) {
                        HarnessLink.open(task: task)
                    }
                    .id(task.id)
                    .frame(
                        maxWidth: IslandFlags.fixedPanel
                            ? model.designNotchWidth + IslandMetrics.collapsedExtraWidth
                            : .infinity
                    )
                    .padding(.horizontal, IslandMetrics.surfaceBleed)
                    .transition(.opacity)
                    .zIndex(5)
                }

                // 任务完成 / 充电提醒：直接画在岛里；展开时先淡出内容，收起时把岛往下撑高一点
                if let notice = model.notice {
                    Group {
                        if notice.kind == .charge {
                            ChargeNoticeView(title: notice.title)
                        } else {
                            TaskNoticeView(title: notice.title) {
                                HarnessLink.open(title: notice.title, lastActive: notice.lastActive, source: notice.source)
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: 56)
                    .contentShape(Rectangle())
                    .position(x: geo.size.width / 2, y: noticeCenterY)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.92).combined(with: .opacity),
                        removal: .opacity
                    ))
                    .zIndex(10)
                }

                if model.notificationVisible {
                    IslandNotificationOverlay(model: model)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                        .zIndex(20)
                }

                if model.dropActive {
                    VStack(spacing: 9) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 22, weight: .semibold))
                        Text("松开后隔空投送 \(model.dropCount) 个文件")
                            .islandFont(size: 12, weight: .semibold)
                    }
                    .foregroundStyle(.white)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                    .background(
                        Group {
                            if glass {
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .fill(glassAccent.opacity(0.28))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                                            .fill(.ultraThinMaterial.opacity(0.7))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                                            .strokeBorder(.white.opacity(0.42), lineWidth: 1)
                                    )
                                    .padding(6)
                            } else {
                                Color.black.opacity(0.78)
                            }
                        }
                    )
                    .transition(.opacity)
                }
            }
    }
}

/// 固定大窗口 PoC 的画布：窗口尺寸不变，只按同一条 progress 画出当前可见的岛体形状，
/// 并用同一个形状裁切内容。展开内容始终按最终 440 宽排版，不再随窗口逐帧重排。
private struct FixedPanelSurface<Content: View>: View {
    @ObservedObject var motion: IslandTransitionDriver
    let collapsedWidth: CGFloat
    let expandedWidth: CGFloat
    let collapsedHeight: CGFloat
    let expandedHeight: CGFloat
    let bottomRadius: CGFloat
    let containerSize: CGSize
    let content: Content

    init(
        motion: IslandTransitionDriver,
        collapsedWidth: CGFloat,
        expandedWidth: CGFloat,
        collapsedHeight: CGFloat,
        expandedHeight: CGFloat,
        bottomRadius: CGFloat,
        containerSize: CGSize,
        @ViewBuilder content: () -> Content
    ) {
        self.motion = motion
        self.collapsedWidth = collapsedWidth
        self.expandedWidth = expandedWidth
        self.collapsedHeight = collapsedHeight
        self.expandedHeight = expandedHeight
        self.bottomRadius = bottomRadius
        self.containerSize = containerSize
        self.content = content()
    }

    var body: some View {
        let progress = min(1, max(0, motion.progress))
        let width = collapsedWidth + (expandedWidth - collapsedWidth) * progress
        let height = collapsedHeight + (expandedHeight - collapsedHeight) * progress
        content
            .frame(width: containerSize.width, height: containerSize.height, alignment: .top)
            .mask(alignment: .top) {
                IslandSurfaceShape(
                    bottomRadius: bottomRadius,
                    surfaceBleed: IslandMetrics.surfaceBleed
                )
                .fill(Color.white)
                .frame(
                    width: width + IslandMetrics.surfaceBleed * 2,
                    height: height
                )
                .frame(width: containerSize.width, height: containerSize.height, alignment: .top)
            }
    }
}

/// 展开内容的容器：淡入与点击接管都由同一条 progress 决定，
/// 收起动画期间内容不提前从视图树里消失，避免岛缩回去时内容硬切。
private struct ExpansionContainer<Content: View>: View {
    @ObservedObject var motion: IslandTransitionDriver
    let hidden: Bool
    let interactive: Bool
    let content: Content

    init(
        motion: IslandTransitionDriver,
        hidden: Bool,
        interactive: Bool,
        @ViewBuilder content: () -> Content
    ) {
        self.motion = motion
        self.hidden = hidden
        self.interactive = interactive
        self.content = content()
    }

    private var fade: Double {
        guard !hidden else { return 0 }
        let progress = Double(min(1, max(0, motion.progress)))
        // 收起态保留一个肉眼不可见的非零 alpha：让 Core Animation 提前为展开内容建好
        // backing store。否则展开淡入的第一帧会在主线程同步栅格化整页文字，实测掉 50–90ms。
        return min(1, max(0.01, (progress - 0.08) / 0.72))
    }

    var body: some View {
        content
            .opacity(fade)
            .allowsHitTesting(interactive && fade > 0.95)
    }
}
