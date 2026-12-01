import SwiftUI

struct IslandRootView: View {
    @ObservedObject var media: MediaController
    @ObservedObject var lyrics: LyricsEngine
    @ObservedObject var model: IslandViewModel
    @ObservedObject var harness: HarnessService
    /// 导航里点隔空投送时执行（由窗口控制器接管，避免视图里塞 AppKit 逻辑）。
    var onAirdrop: () -> Void = {}

    /// 提示条占掉的高度：收起态时岛会临时长到 topInset + 56。
    private var noticeCenterY: CGFloat {
        model.expanded
            ? model.topInset + IslandMetrics.expandedHeight / 2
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
        guard !model.expanded, model.notice == nil, model.taskActive else { return nil }
        return model.displayedTask ?? harness.primaryRunning
    }

    /// 收起态任务条里的折叠虚影数量：主任务之外还在跑的任务。
    private var collapsedExtraCount: Int {
        guard !model.expanded, model.notice == nil, model.taskActive else { return 0 }
        return max(0, harness.tasks.filter { $0.running }.count - 1)
    }

    var body: some View {
        let fullHeight = IslandMetrics.expandedHeight + model.topInset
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

                // 封面色只做一圈很淡的边缘柔光，让播放动效和面板有联系，不改变内容语义色。
                if media.nowPlaying.hasTrack {
                    IslandSurfaceShape(
                        bottomRadius: surfaceCorner,
                        surfaceBleed: IslandMetrics.surfaceBleed
                    )
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color(nsColor: media.accent).opacity(0.10),
                                Color(nsColor: media.accent).opacity(0.04),
                                Color(nsColor: media.accent).opacity(0.015)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.2
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .allowsHitTesting(false)
                }

                if model.expanded {
                    ExpandedIslandView(
                        media: media,
                        lyrics: lyrics,
                        model: model,
                        topInset: model.topInset,
                        onAirdrop: onAirdrop
                    )
                    .frame(width: IslandMetrics.expandedWidth, height: fullHeight, alignment: .top)
                    .opacity(model.notice == nil ? 1 : 0)
                    .allowsHitTesting(model.notice == nil)
                    .transition(.opacity)
                }

                // 封面与音波只画一次：展开时在左列，收起时滑到刘海两侧的耳朵里。
                if media.nowPlaying.hasTrack {
                    IslandHeroView(
                        track: media.nowPlaying,
                        accent: media.accent,
                        expanded: model.expanded,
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

                if let task = collapsedTask {
                    CollapsedTaskView(task: task, extraCount: collapsedExtraCount, topInset: model.topInset) {
                        HarnessLink.openSession(title: task.title, lastActive: task.lastActive)
                    }
                    .id(task.id)
                    .padding(.horizontal, IslandMetrics.surfaceBleed)
                    .transition(.opacity)
                    .zIndex(5)
                }

                // 任务完成提示：直接画在岛里；展开时先淡出内容，收起时把岛往下撑高一点
                if let notice = model.notice {
                    TaskNoticeView(title: notice.title) {
                        HarnessLink.openSession(title: notice.title, lastActive: notice.lastActive)
                    }
                    .frame(width: geo.size.width, height: 56)
                    .contentShape(Rectangle())
                    .position(x: geo.size.width / 2, y: noticeCenterY)
                    .transition(.opacity)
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
        .animation(.easeOut(duration: 0.18), value: model.notice)
        .animation(.easeOut(duration: 0.2), value: model.taskActive)
        .animation(.easeOut(duration: 0.2), value: model.taskExtraCount)
        .animation(.easeInOut(duration: 0.24), value: model.displayedTask?.id)
        .contextMenu {
            Button("退出灵动岛") { NSApp.terminate(nil) }
        }
    }
}
