import AppKit
import SwiftUI

/// 封面与音波的"主视图"：展开和收起共用同一份，靠位置与尺寸的动画在两种形态间滑过去，
/// 这样收起/展开时封面是"飞过去"的，而不是一个消失另一个冒出来。
///
/// 坐标一律用"当前窗口内"的坐标（hostWidth 由 GeometryReader 传入），
/// 因为窗口在动画中会被裁切，用固定宽度的画布会被居中裁掉。
struct IslandHeroView: View {
    var track: NowPlaying
    var accent: NSColor
    var expanded: Bool
    var topInset: CGFloat
    var notchWidth: CGFloat
    var hostWidth: CGFloat
    /// 顶部外扩后，展开态内容相对窗口左边多出的偏移。
    var surfaceInset: CGFloat = 0
    /// 播放源选择器打开时，封面位上改成当前播放器的应用图标（由内容层绘制）。
    var coverHidden = false

    private var accentColor: Color { Color(nsColor: accent) }

    private var collapsedWidth: CGFloat {
        IslandMetrics.collapsedExtraWidth + notchWidth
    }

    private var wing: CGFloat { IslandMetrics.collapsedExtraWidth / 2 }
    private var contentTop: CGFloat { topInset + 6 }
    private var coverSize: CGFloat { expanded ? 34 : 24 }

    /// 展开态：左列里 18pt 内边距 + 34pt 封面。
    /// 收起态：窗口正中两侧的"耳朵"中心，左侧那块再往左上挪一点贴住刘海。
    private var coverCenter: CGPoint {
        if expanded {
            return CGPoint(x: surfaceInset + 18 + 17, y: contentTop + 17)
        }
        return CGPoint(
            x: (hostWidth - collapsedWidth) / 2 + wing / 2 - 4,
            y: topInset / 2 - 2.5
        )
    }

    /// 展开态：贴在左列右边缘（标题右侧）；收起态：右耳正中。
    private var waveCenter: CGPoint {
        if expanded {
            return CGPoint(x: surfaceInset + 18 + 200 - 9, y: contentTop + 17)
        }
        return CGPoint(
            x: (hostWidth + collapsedWidth) / 2 - wing / 2,
            y: topInset / 2
        )
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            cover
                .frame(width: coverSize, height: coverSize)
                .position(coverCenter)
                .opacity(coverHidden ? 0 : 1)

            wave
                .scaleEffect(expanded ? 0.82 : 1.0)
                .position(waveCenter)
        }
        .frame(width: hostWidth, height: IslandMetrics.expandedHeight + topInset, alignment: .topLeading)
        .allowsHitTesting(false)
        .animation(
            .timingCurve(0.33, 0, 0.2, 1, duration: expanded ? 0.36 : 0.24),
            value: expanded
        )
        .animation(.easeInOut(duration: 0.22), value: track.title + "|" + track.artist)
    }

    private var cover: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.09))
            if let image = track.artwork {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    // 换歌 / 换播放源时封面交叉淡入，不硬切
                    .id(track.title + "|" + track.artist)
                    .transition(.opacity)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: expanded ? 14 : 11, weight: .medium))
                    .foregroundStyle(accentColor.opacity(0.9))
            }
        }
        .clipShape(Circle())
    }

    private var wave: some View {
        WaveBarsView(color: accent, playing: track.isPlaying)
            .frame(width: 18, height: 18)
    }
}
