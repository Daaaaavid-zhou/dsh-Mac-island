import AppKit
import SwiftUI

/// 扁平的横向布局：左边媒体与控件，右边歌词。
struct ExpandedIslandView: View {
    @ObservedObject var media: MediaController
    @ObservedObject var lyrics: LyricsEngine
    @ObservedObject var netease: NeteaseBridge = NeteaseBridge.shared
    @ObservedObject var model: IslandViewModel
    /// 展开态顶部为刘海预留的空白（pt）。
    var topInset: CGFloat = 0
    /// 点导航里的隔空投送图标时触发。
    var onAirdrop: () -> Void = {}

    private var track: NowPlaying { media.nowPlaying }

    var body: some View {
        VStack(spacing: 0) {
            // 导航条占据刘海高度的左右两块"耳朵"，不额外增加面板高度
            IslandNavBar(
                section: $model.section,
                pickerOpen: $model.sourcePickerOpen,
                notchWidth: model.notchWidth,
                onAirdrop: onAirdrop
            )
            .frame(height: topInset)

            if model.section == .tasks {
                // 任务面板需要整行宽度，不分左右两栏
                TaskBoardView()
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
                    .padding(.bottom, 12)
                    .frame(maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    Group {
                        if model.section == .calendar {
                            MonthCalendarView()
                        } else if model.section == .weather {
                            WeatherPanelView()
                        } else if track.hasTrack {
                            mediaColumn
                        } else {
                            emptyColumn
                        }
                    }
                    .frame(width: 200)

                    Rectangle()
                        .fill(Color.white.opacity(0.07))
                        .frame(width: 1)
                        .padding(.vertical, 6)

                    rightColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 12)
                .frame(maxHeight: .infinity)
            }
        }
    }

    // MARK: - 右栏（歌词 / 日程）

    @ViewBuilder
    private var rightColumn: some View {
        if model.section == .weather {
            WeatherDetailView()
        } else if showAgenda {
            AgendaView()
        } else if track.isExternal {
            externalColumn
        } else if track.hasTrack {
            LyricsPanelView(lines: lyrics.lines, elapsed: track.elapsed, loading: lyrics.loading)
        } else {
            VStack(spacing: 7) {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 13, weight: .light))
                    .foregroundStyle(.white.opacity(0.22))
                Text("播放后会在这里滚动歌词")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.3))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 外部音源（视频 / 播客 / 别的播放器）拿不到歌词，右栏只留一句说明。
    private var externalColumn: some View {
        Text("暂未找到歌词")
            .font(.system(size: 11.5))
            .foregroundStyle(.white.opacity(0.34))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 日历优先；ISLAND_FORCE_AGENDA=1 仍然可以强制显示日程。
    private var showAgenda: Bool {
        model.section == .calendar || ForceAgenda.on
    }

    // MARK: - 空状态

    private var emptyColumn: some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: "music.note")
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(.white.opacity(0.3))
            Text("还没读到正在播放的歌曲")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
            Text(emptyHint)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.26))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                if netease.appRunning && !netease.connected {
                    EmptyChip(title: netease.restarting ? "正在接管…" : "接管网易云") { netease.takeOver() }
                }
                if !netease.appRunning {
                    EmptyChip(title: "打开网易云") { openNetEase() }
                }
                EmptyChip(title: "重新检测") {
                    AudioActivity.shared.promoteBaseline()
                    media.refresh()
                }
            }
            .padding(.top, 3)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: - 左列

    private var mediaColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: 8)
            if !track.isExternal {
                progressBlock
                Spacer(minLength: 6)
                controls
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 11) {
            if model.sourcePickerOpen {
                sourcePicker
            } else {
                // 封面由 IslandHeroView 统一绘制，这里只放一个透明的点击区
                Button {
                    model.sourcePickerOpen = true
                } label: {
                    Color.clear
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("切换播放源")

                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .allowsTightening(true)
                    Text(track.artist.isEmpty ? "未知歌手" : track.artist)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .layoutPriority(1)
                Spacer(minLength: 2)
                // 音波同样交给主视图，这里只留出它占据的宽度
                Color.clear.frame(width: 18, height: 12)
            }
        }
        .frame(height: 34)
        .animation(.easeOut(duration: 0.18), value: model.sourcePickerOpen)
    }

    /// 点开封面后：当前源留在封面位，其余最近的播放源向右滑出一排，可横向滑动。
    private var sourcePicker: some View {
        HStack(spacing: 8) {
            if let current = currentSource {
                sourceButton(current, isCurrent: true)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(otherSources) { source in
                        sourceButton(source, isCurrent: false)
                    }
                }
                .padding(.trailing, 2)
            }
            .frame(height: 34)
        }
        .transition(.move(edge: .leading).combined(with: .opacity))
    }

    private var currentSource: PlaybackSource? {
        media.sources.first(where: { $0.isCurrent }) ?? media.sources.first
    }

    private var otherSources: [PlaybackSource] {
        let currentID = currentSource?.id
        return media.sources.filter { $0.id != currentID }
    }

    private func sourceButton(_ source: PlaybackSource, isCurrent: Bool) -> some View {
        Button {
            if !isCurrent {
                media.selectSource(source.id)
            }
            model.sourcePickerOpen = false
        } label: {
            SourceIconView(image: source.icon, size: 34, highlighted: isCurrent)
        }
        .buttonStyle(.plain)
        .help(source.name)
    }

    private var artwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.08))
            if let image = track.artwork {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.28))
            }
        }
        .frame(width: 34, height: 34)
    }

    private var progressBlock: some View {
        VStack(spacing: 5) {
            ProgressBar(progress: track.progress) { ratio in
                media.seek(to: ratio * track.duration)
            }
            HStack {
                Text(Self.time(track.elapsed))
                Spacer()
                Text(Self.time(track.duration))
            }
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.32))
        }
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button { media.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 14))
            }
            Button { media.togglePlayPause() } label: {
                Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 19))
            }
            Button { media.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 14))
            }
            Button { netease.cyclePlayMode() } label: {
                Image(systemName: playModeIcon).font(.system(size: 13.5))
            }
            .help(playModeTitle)
            .disabled(!netease.connected)
            .opacity(netease.connected ? 1 : 0.3)
        }
        .buttonStyle(IslandButtonStyle())
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
    }

    /// 网易云的第四态「顺序播放」不在我们的三态里，遇到它仍显示列表循环。
    private var playModeIcon: String {
        switch netease.state.mode {
        case "singleloop": return "repeat.1"
        case "shuffle": return "shuffle"
        default: return "repeat"
        }
    }

    private var playModeTitle: String {
        switch netease.state.mode {
        case "singleloop": return "单曲循环"
        case "shuffle": return "随机播放"
        case "order": return "顺序播放"
        default: return "列表循环"
        }
    }

    /// 空状态的说明文案。
    private var emptyHint: String {
        if netease.connected { return "网易云已连接，播放一首歌就会亮起来" }
        if netease.appRunning { return "网易云在运行，需要重启一次才能读取播放状态" }
        return "先在网易云音乐里播放一首歌"
    }

    private func openNetEase() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.netease.163music") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 播放源图标：圆形底 + 应用图标。
struct SourceIconView: View {
    let image: NSImage?
    var size: CGFloat = 34
    var highlighted = false

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.1))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size * 0.72, height: size * 0.72)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.3, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle().strokeBorder(
                Color.white.opacity(highlighted ? 0.55 : 0.1),
                lineWidth: highlighted ? 1.2 : 0.6
            )
        )
        .contentShape(Circle())
    }
}

/// 空状态下的小圆角按钮。
struct EmptyChip: View {
    let title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(Color.white.opacity(0.1))
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct IslandButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 30, height: 26)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
    }
}

/// 播放中的三根跳动竖条。用 TimelineView 驱动，避开 @State 宏（CLT 无 Xcode 时宏插件缺失）。
struct PlayingBars: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule()
                        .fill(Color.white.opacity(0.7))
                        .frame(width: 2.5, height: 5 + abs(sin(t * 3.4 + Double(i) * 0.9)) * 8)
                }
            }
            .frame(height: 12)
        }
    }
}

struct ProgressBar: View {
    let progress: Double
    var onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                Capsule()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: max(0, geo.size.width * min(max(progress, 0), 1)))
            }
            .frame(height: 3)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        onSeek(min(max(value.location.x / geo.size.width, 0), 1))
                    }
            )
        }
        .frame(height: 3)
    }
}