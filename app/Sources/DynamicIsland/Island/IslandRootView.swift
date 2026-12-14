import SwiftUI

struct IslandRootView: View {
    @ObservedObject var media: MediaController
    @ObservedObject var lyrics: LyricsEngine
    @ObservedObject var model: IslandViewModel
    @ObservedObject var harness: HarnessService
    /// 展开 / 收起的单条进度时间轴，只往下传给 Hero 与展开内容容器，不在这里订阅。
    var motion: IslandTransitionDriver
    @ObservedObject private var power: PowerService = PowerService.shared
    /// 导航里点隔空投送时执行（由窗口控制器接管，避免视图里塞 AppKit 逻辑）。
    var onAirdrop: () -> Void = {}
    /// 导航里点设置时执行。
    var onSettings: () -> Void = {}

    /// 提示条占掉的高度：收起态时岛会临时长到 topInset + 56。
    private var noticeCenterY: CGFloat {
        model.expanded
            ? model.topInset + model.contentHeight / 2
            : model.topInset + 28
    }

    private var heroOpacity: Double {
        if model.notice != nil { return 0 }
        return model.expanded && model.section != .media ? 0 : 1
    }

    /// 上沿保持贴屏的旧肩线，下面两个角用连续圆角；收起/展开半径不同。
    private var surfaceCorner: CGFloat {
        model.expanded ? IslandMetrics.expandedCorner : IslandMetrics.collapsedCorner
    }

    /// 收起态且 DSH 有任务在跑时，底部多出来的一行任务名与进度条。
    /// 多任务时显示控制器轮播到的那一条。
    private var collapsedTask: HarnessTask? {
        guard !model.expanded, model.notice == nil, model.taskActive, !power.showsCharging else { return nil }
        return model.displayedTask ?? harness.primaryRunning
    }

    /// 收起态任务条里的折叠虚影数量：主任务之外还在跑的任务。
    private var collapsedExtraCount: Int {
        guard !model.expanded, model.notice == nil, model.taskActive else { return 0 }
        return max(0, harness.tasks.filter { $0.running }.count - 1)
    }

    var body: some View {
        let fullHeight = model.contentHeight + model.topInset
        GeometryReader { geo in
            ZStack(alignment: .top) {
                // 黑色底由这里画：上沿旧肩线，下面两角连续圆角。
                IslandSurfaceShape(
                    bottomRadius: surfaceCorner,
                    surfaceBleed: IslandMetrics.surfaceBleed
                )
                .fill(Color.black)
                .frame(width: geo.size.width, height: geo.size.height)
                .allowsHitTesting(false)

                // 常驻在视图树里并保持 opacity 0：第一次展开时不再新建整棵展开界面，
                // 避免起手那一帧因为 SwiftUI 同步布局而错过 vsync（实测首帧拖到 40–75ms）。
                ExpansionContainer(
                    motion: motion,
                    hidden: model.notice != nil,
                    interactive: model.expanded
                ) {
                    ExpandedIslandView(
                        media: media,
                        lyrics: lyrics,
                        model: model,
                        topInset: model.topInset,
                        onAirdrop: onAirdrop,
                        onSettings: onSettings
                    )
                    // 440 的展开宽度放在容器内部；容器本身跟随宿主宽度，
                    // 否则 ZStack 会被 440 撑宽，收起态的任务条、提示条等
                    // 都会按 440 排版后被 320 的岛裁掉两端。
                    .frame(width: IslandMetrics.expandedWidth, height: fullHeight, alignment: .top)
                }
                .frame(width: geo.size.width, height: fullHeight, alignment: .top)

                // 封面与音波只画一次：展开时在左列，收起时滑到刘海两侧的耳朵里。
                // 接入电源时让位给电池耳朵/充电面板，拔掉后自动恢复。
                if media.nowPlaying.hasTrack && !power.showsCharging {
                    IslandHeroView(
                        track: media.nowPlaying,
                        accent: media.accent,
                        motion: motion,
                        topInset: model.topInset,
                        notchWidth: model.notchWidth,
                        hostWidth: geo.size.width,
                        surfaceInset: IslandMetrics.surfaceBleed
                    )
                    // 展开在日历/天气/任务板块时左列被占，封面与音波先退场；提示条显示时也退场
                    .opacity(heroOpacity)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .animation(.easeOut(duration: 0.18), value: model.section)
                    .animation(.easeOut(duration: 0.2), value: media.nowPlaying.hasTrack)
                }

                if !model.expanded && power.showsCharging {
                    ChargingEarsView(
                        topInset: model.topInset,
                        notchWidth: model.notchWidth,
                        hostWidth: geo.size.width
                    )
                    .transition(.opacity)
                    .zIndex(4)
                }

                if let task = collapsedTask {
                    CollapsedTaskView(task: task, extraCount: collapsedExtraCount, topInset: model.topInset) {
                        HarnessLink.open(task: task)
                    }
                    .id(task.id)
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

                if model.dropActive {
                    VStack(spacing: 9) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 22, weight: .semibold))
                        Text("松开后隔空投送 \(model.dropCount) 个文件")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                    .background(Color.black.opacity(0.78))
                    .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .clipShape(
                IslandSurfaceShape(
                    bottomRadius: surfaceCorner,
                    surfaceBleed: IslandMetrics.surfaceBleed
                )
            )

        }
        .animation(.easeOut(duration: 0.2), value: model.expanded)
        .animation(.easeOut(duration: 0.16), value: model.dropActive)
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: model.notice)
        .animation(.easeOut(duration: 0.2), value: model.taskActive)
        .animation(.easeOut(duration: 0.2), value: model.taskExtraCount)
        .animation(.easeInOut(duration: 0.24), value: model.displayedTask?.id)
        .animation(.easeOut(duration: 0.24), value: power.showsCharging)
        .contextMenu {
            Button("退出灵动岛") { NSApp.terminate(nil) }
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
