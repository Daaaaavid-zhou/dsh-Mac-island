import SwiftUI

struct IslandRootView: View {
    @ObservedObject var media: MediaController
    @ObservedObject var lyrics: LyricsEngine
    @ObservedObject var model: IslandViewModel
    /// 导航里点隔空投送时执行（由窗口控制器接管，避免视图里塞 AppKit 逻辑）。
    var onAirdrop: () -> Void = {}

    var body: some View {
        let fullHeight = IslandMetrics.expandedHeight + model.topInset
        GeometryReader { geo in
            ZStack(alignment: .top) {
                // 黑色底与圆角由窗口层绘制（见 IslandWindowController），这样收起态也能圆角。
                if model.expanded {
                    ExpandedIslandView(
                        media: media,
                        lyrics: lyrics,
                        model: model,
                        topInset: model.topInset,
                        onAirdrop: onAirdrop
                    )
                    .frame(width: IslandMetrics.expandedWidth, height: fullHeight, alignment: .top)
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
                        coverHidden: model.expanded && model.sourcePickerOpen
                    )
                    // 展开在日历/天气/任务板块时左列被占，封面与音波先退场
                    .opacity(model.expanded && model.section != .media ? 0 : 1)
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.14), value: model.section)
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
        }
        .clipped()
        .animation(.easeOut(duration: 0.16), value: model.dropActive)
        .contextMenu {
            Button("退出灵动岛") { NSApp.terminate(nil) }
        }
    }
}
