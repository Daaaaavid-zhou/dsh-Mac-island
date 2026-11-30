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

    private var accentColor: Color { Color(nsColor: accent) }

    private var collapsedWidth: CGFloat {
        IslandMetrics.collapsedExtraWidth + notchWidth
    }

    private var wing: CGFloat { IslandMetrics.collapsedExtraWidth / 2 }
    private var contentTop: CGFloat { topInset + 6 }
    private var coverSize: CGFloat { expanded ? 40 : 28 }

    /// 展开态：左列里 18pt 内边距 + 40pt 封面。
    /// 收起态：窗口正中两侧的"耳朵"中心，左侧那块再往左上挪一点贴住刘海。
    private var coverCenter: CGPoint {
        if expanded {
            return CGPoint(x: 18 + 20, y: contentTop + 20)
        }
        return CGPoint(
            x: (hostWidth - collapsedWidth) / 2 + wing / 2 - 4,
            y: topInset / 2 - 2.5
        )
    }

    /// 展开态：贴在左列右边缘（标题右侧）；收起态：右耳正中。
    private var waveCenter: CGPoint {
        if expanded {
            return CGPoint(x: 18 + 182 - 9, y: contentTop + 20)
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
    }

    private var cover: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.09))
            if let image = track.artwork {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: expanded ? 14 : 11, weight: .medium))
                    .foregroundStyle(accentColor.opacity(0.9))
            }
        }
        .clipShape(Circle())
        .overlay(
            Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
        )
    }

    private var wave: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !track.isPlaying)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [accentColor.opacity(0.95), accentColor.opacity(0.45)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 2.6, height: barHeight(index: index, time: t))
                }
            }
            .frame(height: 18)
        }
    }

    private func barHeight(index: Int, time: Double) -> CGFloat {
        guard track.isPlaying else { return 4 }
        let phase = time * 4.6 + Double(index) * 0.9
        let level = 0.25 + abs(sin(phase)) * 0.75
        return 4 + CGFloat(level) * 12
    }
}
