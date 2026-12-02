import SwiftUI

struct LyricsPanelView: View {
    let lines: [LyricLine]
    let elapsed: Double
    let loading: Bool
    /// 点某一句歌词时跳转到这一句的时间点。
    var onSeek: (Double) -> Void = { _ in }

    /// 当前行不压在中线上，略高一点，整块歌词看起来更靠上。
    private let focusAnchor = UnitPoint(x: 0.5, y: 0.43)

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

    private func lineColor(index: Int) -> Color {
        index == currentIndex ? .white : .white.opacity(0.3)
    }

    var body: some View {
        Group {
            if loading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).scaleEffect(0.7)
                    Text("匹配歌词…")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.35))
                }
            } else if lines.isEmpty {
                Text("暂无歌词")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.3))
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 9) {
                            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                Button {
                                    onSeek(line.time)
                                } label: {
                                    Text(line.text.isEmpty ? " " : line.text)
                                        .font(.system(
                                            size: index == currentIndex ? 14.5 : 12,
                                            weight: index == currentIndex ? .semibold : .regular
                                        ))
                                        .foregroundStyle(lineColor(index: index))
                                        .multilineTextAlignment(.center)
                                        .lineLimit(2)
                                        .lineSpacing(1)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .focusable(false)
                                .help("点击跳到这句")
                                .accessibilityHint("跳转到这句歌词")
                                .id(line.id)
                                .animation(.easeOut(duration: 0.2), value: currentIndex)
                                .scaleEffect(index == currentIndex ? 1.0 : 0.985)
                            }
                        }
                        .padding(.vertical, 60)
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.24),
                                .init(color: .black, location: 0.76),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .onChange(of: currentIndex) { _, newValue in
                        guard lines.indices.contains(newValue) else { return }
                        withAnimation(.easeOut(duration: 0.35)) {
                            proxy.scrollTo(lines[newValue].id, anchor: focusAnchor)
                        }
                    }
                    .onAppear {
                        guard lines.indices.contains(currentIndex) else { return }
                        let target = lines[currentIndex].id
                        proxy.scrollTo(target, anchor: focusAnchor)
                        // 首次布局未完成时 scrollTo 会落在错误位置，延后补一次
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            proxy.scrollTo(target, anchor: focusAnchor)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            proxy.scrollTo(target, anchor: focusAnchor)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}