import AppKit
import SwiftUI

/// 扁平的横向布局：左边媒体与控件，右边歌词。
struct ExpandedIslandView: View {
    @ObservedObject var media: MediaController
    @ObservedObject var lyrics: LyricsEngine
    @ObservedObject var netease: NeteaseBridge = NeteaseBridge.shared
    @ObservedObject var model: IslandViewModel
    @ObservedObject private var power: PowerService = PowerService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 展开态顶部为刘海预留的空白（pt）。
    var topInset: CGFloat = 0
    /// 点导航里的隔空投送图标时触发。
    var onAirdrop: () -> Void = {}
    /// 点导航最右侧的设置图标时触发。
    var onSettings: () -> Void = {}
    /// 点顶栏固定的锁定键时触发。
    var onToggleLock: () -> Void = {}

    private var track: NowPlaying { media.nowPlaying }
    /// 没有曲目信息，或者调试强制空态。
    private var isEmptyMedia: Bool { !track.hasTrack || IslandFlags.emptyPreview }
    /// B站 只展示进度：没有可靠的 seek 通道，拖动还会把 B站 短暂切到前台。
    private var isBilibili: Bool { media.currentSourceID == BiliRemote.bundleID }

    var body: some View {
        ZStack {
            if power.showsCharging {
                ChargingFlashView()
                    .transition(.opacity)
                    .zIndex(20)
            } else {
                content
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.34), value: power.showsCharging)
    }

    private var content: some View {
        VStack(spacing: 0) {
            // 导航条占据刘海高度的左右两块"耳朵"，不额外增加面板高度
            IslandNavBar(
                section: $model.section,
                pickerOpen: $model.sourcePickerOpen,
                notchWidth: model.designNotchWidth,
                onAirdrop: onAirdrop,
                onSettings: onSettings,
                locked: model.locked,
                onToggleLock: onToggleLock
            )
            .frame(height: topInset)
            .zIndex(2)

            if model.section == .camera {
                CameraPanelView()
                    .padding(.horizontal, 18)
                    .padding(.top, 3)
                    .padding(.bottom, 6)
                    .frame(maxHeight: .infinity)
            } else if model.section == .settings {
                // 设置页直接长在岛里，不再另开系统窗口。
                SettingsView(settings: NavigationSettings.shared)
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 10)
                .frame(maxHeight: .infinity)
            } else if model.section == .vpn {
                // VPN 面板同样需要整行宽度
                VPNPanelView()
                    .padding(.horizontal, 18)
                    .padding(.top, 3)
                    .padding(.bottom, 6)
                    .frame(maxHeight: .infinity)
            } else if model.section == .tasks {
                // 任务面板需要整行宽度，不分左右两栏
                TaskBoardView()
                    .padding(.horizontal, 18)
                    .padding(.top, 3)
                    .padding(.bottom, 6)
                    .frame(maxHeight: .infinity)
            } else if model.section == .notes {
                // 备忘录整宽展示：标题列表与事项详情共用同一块岛体。
                NotesPanelView()
                    .padding(.horizontal, NotesLayout.horizontalPadding)
                    .padding(.top, NotesLayout.topPadding)
                    .padding(.bottom, NotesLayout.bottomPadding)
                    .frame(maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    Group {
                        if model.section == .calendar {
                            MonthCalendarView(compact: !model.agendaExpanded)
                        } else if model.section == .weather {
                            WeatherPanelView()
                        } else if isEmptyMedia {
                            emptyColumn
                        } else {
                            mediaColumn
                        }
                    }
                    .frame(width: 200)
                    .id(mediaIdentity)
                    .transition(.opacity)

                    Rectangle()
                        .fill(Color.white.opacity(0.07))
                        .frame(width: 1)
                        .padding(.vertical, 6)

                    rightColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(lyricIdentity)
                        .transition(.opacity)
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, model.section == .weather ? 5 : 12)
                .frame(maxHeight: .infinity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: mediaIdentity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: lyricIdentity)
            }
        }
    }

    /// 左列内容身份：换音源（网易云 ↔ 外部应用）或从空到有歌时整块淡入淡出，不硬切。
    private var mediaIdentity: String {
        if isEmptyMedia { return "empty" }
        if track.isExternal { return "external:" + track.appName }
        return "track"
    }

    /// 右栏内容身份：歌词 / 外部来源 / 日程 / 天气 / 空。
    private var lyricIdentity: String {
        if model.section == .weather { return "weather" }
        if showAgenda { return "agenda" }
        if isEmptyMedia { return "empty" }
        if track.isExternal { return "external" }
        return "lyrics"
    }

    // MARK: - 右栏（歌词 / 日程）

    @ViewBuilder
    private var rightColumn: some View {
        if model.section == .weather {
            WeatherDetailView()
        } else if showAgenda {
            AgendaView(expanded: $model.agendaExpanded)
        } else if track.isExternal {
            externalColumn
        } else if isEmptyMedia {
            LyricsPanelView(lines: [], elapsed: 0, loading: false)
        } else {
            LyricsPanelView(
                lines: lyrics.lines,
                elapsed: track.elapsed,
                loading: lyrics.loading,
                onSeek: { seconds in
                    DebugLog.line("lyric seek seconds=\(Int(seconds)) duration=\(Int(track.duration))")
                    guard track.duration > 0 else { return }
                    media.seek(to: min(max(0, seconds), track.duration))
                }
            )
        }
    }

    /// 外部音源（视频 / 播客 / 别的播放器）拿不到歌词，右栏只留一句说明。
    private var externalColumn: some View {
        Text(isBilibili ? "暂未获取歌词" : (track.duration > 0 ? "拖动进度条跳转" : "暂未找到歌词"))
            .islandFont(size: 11.5)
            .foregroundStyle(.white.opacity(0.34))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 日历优先；ISLAND_FORCE_AGENDA=1 仍然可以强制显示日程。
    private var showAgenda: Bool {
        model.section == .calendar || ForceAgenda.on
    }

    // MARK: - 空状态

    private var emptyColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            emptySourceList
            Spacer(minLength: 8)
            VStack(spacing: 5) {
                ProgressBar(progress: 0, interactive: false) { _ in }
                HStack {
                    Text("0:00")
                    Spacer()
                    Text("0:00")
                }
                .islandFont(size: 9.5, weight: .medium, design: .monospaced)
                .foregroundStyle(.white.opacity(0.32))
            }
            Spacer(minLength: 6)
            HStack(spacing: 18) {
                Button {} label: {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 19))
                }
                .disabled(true)
                .help("暂无播放")
            }
            .buttonStyle(IslandButtonStyle())
            .foregroundStyle(.white.opacity(0.38))
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        // 没有播放时直接自己尝试接管网易云，不再显示「接管网易云」按钮。
        .onAppear { netease.autoTakeOverIfNeeded() }
        .onChange(of: netease.appRunning) { _, running in
            if running { netease.autoTakeOverIfNeeded() }
        }
    }

    /// 空态里额外列出的已安装音乐软件（按常用顺序）。
    /// 不包含视频播放器和浏览器；没装的应用会被过滤掉。
    private static let installedMusicPlayers: [(id: String, name: String)] = [
        ("com.apple.Music", "Apple Music"),
        ("com.tencent.QQMusicMac", "QQ 音乐"),
        ("com.spotify.client", "Spotify"),
        ("com.kugou.mac.Music", "酷狗音乐"),
        ("com.kuwo.mac", "酷我音乐")
    ]

    /// 空态的软件列表：网易云音乐固定第一位（关着也能点开），接着是其他已安装的音乐软件，
    /// 最后是最近使用 / 已经打开的其他播放源。
    private var emptySources: [PlaybackSource] {
        let neteaseSource = media.sources.first(where: { $0.id == "netease" }) ?? PlaybackSource(
            id: "netease",
            name: "网易云音乐",
            icon: AudioActivity.shared.icon(forBundleID: "com.netease.163music"),
            isCurrent: false
        )
        var list: [PlaybackSource] = [neteaseSource]
        var seen: Set<String> = ["netease"]
        for app in Self.installedMusicPlayers where NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) != nil {
            let id = AudioActivity.normalizedBundleID(app.id)
            guard seen.insert(id).inserted else { continue }
            if let existing = media.sources.first(where: { $0.id == id }) {
                list.append(existing)
            } else {
                list.append(PlaybackSource(
                    id: id,
                    name: app.name,
                    icon: AudioActivity.shared.icon(forBundleID: id),
                    isCurrent: false
                ))
            }
        }
        for source in media.sources {
            let id = source.id == "netease" ? "netease" : AudioActivity.normalizedBundleID(source.id)
            guard seen.insert(id).inserted else { continue }
            list.append(source)
        }
        return list
    }

    /// 占住播放页标题/封面的位置：和播放页的播放源选择器一样的横向图标列表，
    /// 展示网易云、已安装音乐软件和最近用过的软件。
    private var emptySourceList: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(emptySources) { source in
                    Button {
                        activateSource(source)
                    } label: {
                        SourceIconView(image: source.icon, size: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开 \(source.name)")
                    .accessibilityHint("打开对应的播放应用")
                    .help("打开 \(source.name)")
                }
            }
            .padding(.trailing, 2)
        }
        .frame(height: 34)
    }

    private func activateSource(_ source: PlaybackSource) {
        DebugLog.line("empty source activate \(source.id)")
        if source.id == "netease" {
            openNetEase()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.id) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else if let running = NSRunningApplication.runningApplications(withBundleIdentifier: source.id).first {
            running.activate(options: [.activateAllWindows])
        }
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
            } else if track.duration > 0 {
                // B站等外部视频：有 AX 读到的时长时才显示进度和播放控制。
                progressBlock
                Spacer(minLength: 6)
                externalControls
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 11) {
            // 封面由 IslandHeroView 统一绘制，这里只放一个透明的点击区。
            // 展开时唱片留在原位，其他播放源从唱片后面向右滑出来。
            Button {
                model.sourcePickerOpen.toggle()
            } label: {
                Color.clear
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.sourcePickerOpen ? "收起播放源" : "切换播放源")
            .accessibilityValue(model.sourcePickerOpen ? "已展开" : "已收起")
            .accessibilityHint(model.sourcePickerOpen ? "收起其他播放源" : "展开其他可切换的播放源")
            .help(model.sourcePickerOpen ? "收起播放源" : "切换播放源")

            ZStack(alignment: .leading) {
                titleBlock
                    .opacity(model.sourcePickerOpen ? 0 : 1)
                    .offset(x: model.sourcePickerOpen ? 10 : 0)
                    .allowsHitTesting(!model.sourcePickerOpen)
                    .animation(
                        reduceMotion ? nil : (model.sourcePickerOpen
                            ? .easeOut(duration: 0.12)
                            : .easeOut(duration: 0.18).delay(0.1)),
                        value: model.sourcePickerOpen
                    )

                sourcePicker
                    .opacity(model.sourcePickerOpen ? 1 : 0)
                    .offset(x: model.sourcePickerOpen ? 0 : -18)
                    .scaleEffect(model.sourcePickerOpen ? 1 : 0.96, anchor: .leading)
                    .allowsHitTesting(model.sourcePickerOpen)
                    .animation(
                        reduceMotion ? nil : (model.sourcePickerOpen
                            ? .spring(response: 0.42, dampingFraction: 0.86).delay(0.05)
                            : .easeIn(duration: 0.16)),
                        value: model.sourcePickerOpen
                    )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 34)
    }

    private var titleBlock: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(primaryMediaTitle)
                    .islandFont(size: 19, weight: .semibold)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .allowsTightening(true)
                Text(secondaryMediaTitle)
                    .islandFont(size: 11.5)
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

    /// 外部媒体（B站 / Chrome / 播客等）拿不到曲目时，主标题直接显示正在出声的应用，
    /// 内容标题退到第二行；这样一眼能看出是哪个应用在放，而不是一条网页标题。
    private var primaryMediaTitle: String {
        if track.isExternal {
            return track.appName.isEmpty ? track.title : track.appName
        }
        return track.title
    }

    private var secondaryMediaTitle: String {
        if track.isExternal {
            if track.title.isEmpty || track.title == track.appName {
                // B站暂停后音频活动可能还会滞留，主标题仍是应用名；这时不要把
                // 旧的「正在播放声音」继续显示出来，状态以 rate 为准。
                if !track.isPlaying { return "已暂停" }
                return track.artist.isEmpty ? "正在播放媒体" : track.artist
            }
            return track.title
        }
        return track.artist.isEmpty ? "未知歌手" : track.artist
    }

    /// 当前唱片留在封面位；其余最近的播放源从唱片后面向右滑出，可横向滑动。
    private var sourcePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(otherSources.enumerated()), id: \.element.id) { index, source in
                    sourceButton(source, isCurrent: false)
                        .offset(x: model.sourcePickerOpen ? 0 : -CGFloat(index + 1) * 7)
                        .animation(
                            reduceMotion ? nil : (model.sourcePickerOpen
                                ? .spring(response: 0.42, dampingFraction: 0.82)
                                    .delay(0.05 + Double(index) * 0.035)
                                : .easeIn(duration: 0.16)),
                            value: model.sourcePickerOpen
                        )
                }
            }
            .padding(.trailing, 2)
        }
        .frame(height: 34)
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isCurrent ? "\(source.name)，当前播放源" : "切换到 \(source.name)")
        .accessibilityValue(isCurrent ? "已选中" : "未选中")
        .accessibilityHint(isCurrent ? "应用当前播放源" : "切换岛屿显示的播放源")
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .help(source.name)
    }

    private var progressBlock: some View {
        VStack(spacing: 5) {
            ProgressBar(progress: track.progress, interactive: !isBilibili) { ratio in
                guard !isBilibili else { return }
                media.seek(to: ratio * track.duration)
            }
            HStack {
                Text(Self.time(track.elapsed))
                Spacer()
                Text(Self.time(track.duration))
            }
            .islandFont(size: 9.5, weight: .medium, design: .monospaced)
            .foregroundStyle(.white.opacity(0.32))
        }
    }

    /// 外部视频只保留播放/暂停；上一首/下一首和循环模式属于音乐播放器。
    private var externalControls: some View {
        HStack(spacing: 18) {
            Button { media.togglePlayPause() } label: {
                Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 19))
            }
            .help(track.isPlaying ? "暂停" : "播放")
        }
        .buttonStyle(IslandButtonStyle())
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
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
                .islandFont(size: 10.5, weight: .medium)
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
