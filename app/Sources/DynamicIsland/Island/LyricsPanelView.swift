import SwiftUI

struct LyricsPanelView: View {
    let lines: [LyricLine]
    let elapsed: Double
    let loading: Bool
    /// 点某一句歌词时跳转到这一句的时间点。
    var onSeek: (Double) -> Void = { _ in }
    @Environment(\.islandAppearance) private var appearance

    private var currentIndex: Int {
        guard !lines.isEmpty else { return 0 }
        var low = 0, high = lines.count - 1, result = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= elapsed + 0.15 {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    var body: some View {
        Group {
            if loading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                    Text("匹配歌词…")
                        .islandFont(size: 11)
                        .foregroundStyle(.white.opacity(0.35))
                }
            } else if lines.isEmpty {
                Text("暂无歌词")
                    .islandFont(size: 11.5)
                    .foregroundStyle(.white.opacity(0.3))
            } else {
                FluidLyricsRepresentable(
                    lines: lines,
                    currentIndex: currentIndex,
                    appearance: appearance,
                    onSeek: onSeek
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
