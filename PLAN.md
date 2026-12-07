# macOS 灵动岛（Dynamic Island）— 设计定稿

## 环境事实（侦察于 2026-11-30 17:20）
- macOS 27.2.1 (26B131), arm64
- 仅 Command Line Tools，无 Xcode（xcodebuild 不可用）
- swiftc / Swift 6.4.2，SDK: /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk
- MediaRemote 私有框架：dlopen 成功，MRMediaRemoteGetNowPlayingInfo /
  MRMediaRemoteSendCommand / MRMediaRemoteRegisterForNowPlayingNotifications /
  MRMediaRemoteSetElapsedTime / MRMediaRemoteGetNowPlayingApplicationIsPlaying 符号齐全
- EventKit 在 SDK 内可用
- 0 个代码签名身份 → 只能 ad-hoc 签名（codesign -s -）

## 构建方式
SPM 可执行目标 + 脚本组装 .app（Info.plist / PkgInfo / ad-hoc codesign）。
不走 Xcode 工程（无 Xcode）。纯代码 SwiftUI + AppKit，不用 xib。

## 模块
- Island/  NSPanel(borderless, .statusBar 层级, canJoinAllSpaces + fullScreenAuxiliary)
           刘海检测：NSScreen.safeAreaInsets.top > 0；无刘海屏幕退化为菜单栏下方胶囊
           状态机：collapsed pill → hover 展开 → 媒体 / 歌词 / 隔空投送 / 日历
- Media/   MediaRemoteBridge(dlopen) 全局 now-playing + 命令；AppleScript 兜底 Music/Spotify
- Lyrics/  LRC 解析 + 时间轴滚动；歌词源可插拔（本地 .lrc 目录优先，网络源默认关闭）
- AirDrop/ 拖入文件 → 展开成文件 chip → NSSharingService(.sendViaAirDrop) 唤起隔空投送
- Calendar/EventKit 今日日程 + 下一事件倒计时
- Settings/ 权限引导 + 模块开关

## 关键约束
- 不能把像素画进刘海本体：面板中间区域视觉上被刘海遮挡，UI 必须环绕刘海布局
- ad-hoc 签名下 TCC 授权绑定 cdhash，重新构建后日历/自动化权限会重新弹窗 → 固定 .app 路径，收尾时定型
- 灵动岛为 .accessory（无 Dock 图标、无菜单栏图标可选）

## 里程碑
M1 岛壳 + 媒体控制 + 封面 + 进度 + LRC 歌词
M2 拖拽隔空投送 + 日历 + 设置/权限页 + 毛玻璃与动效打磨

## 验证方式
构建 → open .app → screencapture -x 截图 → 看图核对渲染，不靠"应该没问题"

## 网易云适配（2026-11-30 17:22 实测）
- 客户端：/Applications/NeteaseMusic.app，bundle com.netease.163music，版本 3.1.14.3459，是 CEF/Electron 应用
- 歌词接口匿名可用（需带 Referer: https://music.163.com/ 与常规 UA，否则 403）：
  - 搜索 GET https://music.163.com/api/search/get?s=<urlencoded>&type=1&limit=5
  - 歌词 GET https://music.163.com/api/song/lyric?id=<id>&lv=-1&kv=-1&tv=-1
  - 实测《起风了》返回 71 行带毫秒时间戳的 LRC，uncollected 为 None，无需登录
- 无版权/无歌词曲目返回单行 "[00:00.00]暂无歌词"，UI 必须识别并降级为纯封面视图
- fee=8 的 VIP 曲目歌词同样能取到，说明歌词不受付费墙限制
- 平台以刘海内置屏为主 → 布局以刘海为锚点，无刘海屏幕作为次级退化分支

## 实现要点与踩坑（2026-11-30 定型）
- MediaRemote 已证伪：ad-hoc 签名进程拿不到 now playing，改用网易云 CDP（--remote-debugging-port=9222）读界面 + 点击它的按钮
- 无 Xcode 只有 CLT：SwiftUI 宏不可用，项目内禁用 @State/@Binding，状态一律 ObservableObject + @Published，动画用 TimelineView
- 面板尺寸：收起 332×38（刘海 208 + 两侧各 62 耳朵），展开 440×194（内容 156 + 刘海 37.5）
- 圆角只圆下沿（CALayer 左上原点，maskedCorners 用 MinY），上沿贴屏幕顶不圆
- 交互：40Hz 轮询鼠标坐标做悬停判定（SwiftUI .onHover 在窗口改尺寸时会误判离开），进入确认 0.05s、离开 0.4s 后收起；窗口动画 0.36/0.24 + 曲线 (0.33,0,0.2,1)
- 封面与音波是同一个 IslandHeroView：展开时在左列、收起时滑到两侧耳朵，靠 expanded 状态驱动 position/尺寸动画（0.36/0.24 同曲线）与窗口动画对齐
- 关键坑：SwiftUI 里放一个比窗口更宽的固定画布，窗口变窄时整块内容不绘制（窗口 332 宽、画布 440 宽时收起态全黑）。
  修法：用 GeometryReader 把当前窗口宽度传进子视图（hostWidth），所有坐标都在"窗口内"算，不再用超宽画布
- 顶部导航条放在刘海高度的左右耳朵里（媒体/日历在左，隔空投送/AI 在右），不额外增加面板高度
- 日历板块（点导航里的日历）：左列换成 Sources/DynamicIsland/Island/MonthCalendarView.swift 的月历
  （周一开头、今天描边、选中日反白），右列是那天的日程列表；CalendarService 增加 selectedDate + select(_:)，
  60s 定时刷新沿用同一日期；展开在日历板块时封面/音波淡出（左列已被月历占用）
- 月历翻月：CalendarService 增加 displayMonth（当前显示的月份 1 号）+ shiftMonth(_:)；翻月时把选中日期落到
  那个月 1 号并 reload（右栏跟着走）；select(_:) 也会同步 displayMonth，所以点「今天」就跳回本月。
  网格 rows 改成按 displayMonth 生成，标题跨年时显示「yyyy年M月」
- 播放模式按钮：读 `[data-testid=tid_playmode_btn]` 里 `span[aria-label]` 的值（order/loop/singleloop/shuffle），
  点它就能切网易云的播放模式。两个坑：① `el.click()` 对它是无效的，必须手动派发 pointerdown/mousedown/pointerup/mouseup/click
  一整套事件；② 网易云自己有第四态「顺序播放」，落在那态时再点一下跳到列表循环，所以岛上只有列表循环/单曲循环/随机播放三态
- 日历 TCC 只在 open 启动时归属正确（直接 spawn 二进制不弹窗、状态永远 notDetermined）
- 签名身份固定（2026-11-30 晚定型）：ad-hoc 签名每次编译 cdhash 都变，TCC 的 designated requirement 随之失效，
  于是每改一行代码都要 tccutil reset 重新授权一次。改成**固定自签名证书**后 DR 变成「identifier + 证书」，
  重编译/重装都不再丢授权。scripts/setup-signing.sh 负责建身份（幂等），scripts/build-app.sh 自动用它签
  - 身份：CN=DynamicIsland Dev，SHA-1 6CB623B8AFB3DC05E43AA3AE9BA47AEC7753CEA1，专用钥匙串
    ~/Library/Keychains/island-signing-db，密码 islandpass（脚本里有默认值）
  - 坑 ①：`security find-identity -v -p codesigning` 永远显示 0 valid identities（自签名不受信任），
    但 `codesign -s <SHA1>` 照样能签成功，别被这条误导
  - 坑 ②：`security create-keychain ... island-signing` 在 macOS 27 落盘是 `island-signing-db`（无后缀），
    后续命令必须用这个真实路径
  - 坑 ③：不设 partition list 时 codesign 报 errSecInternalComponent；顺序是 unlock-keychain →
    import -P island → set-key-partition-list -S apple-tool:,apple: -s
  - 坑 ④：p12 用 LibreSSL 导出时别加 -legacy / -macalg sha1（会 MAC verification failed），默认参数即可
- 收起态宽度 = 刘海 208 + 两侧耳朵各 46（IslandMetrics.collapsedExtraWidth = 92）→ 300pt，收起时封面/音波在耳朵里
- 天气板块（点导航里的太阳）：左列 WeatherPanelView（地名 + 5 天高低温折线 + 每天高低温/天气图标），
  右列 WeatherDetailView（当前温度、今天高低温、体感/湿度/风速/降水），Service 在 Sources/DynamicIsland/Weather/
  - 定位：CoreLocation 优先，8 秒拿不到坐标就退回 ipwho.is 的 IP 定位；天气数据来自 Open-Meteo（无需 key）
  - 坑 ①：macOS 上 `CLAuthorizationStatus.authorizedWhenInUse` 是 unavailable（编译直接报错），只能用 `.authorizedAlways`（两者同值 3）
  - 坑 ②：`requestWhenInUseAuthorization()` 后系统回调很快，实测 status 从 0 跳到 3，没有可见弹窗也能拿到坐标，
    所以别用"有没有弹窗"判断授权成功，要看日志里的 status 与是否走了 IP 兜底
  - 折线是 GeometryReader + Path 手绘（高温实线渐变、低温虚线），没有引第三方图表库
- 顶部导航必须严格落在刘海两侧的"耳朵"里：面板宽 440、刘海 208，所以每条耳朵只有 116pt 可视宽度，
  超出部分会被屏幕物理开孔挡住（第三个 tab 的太阳图标曾有一角被切）。IslandNavBar 现在按 notchWidth 算
  earWidth = (expandedWidth - notchWidth) / 2，左右两组各自居中对齐在这个宽度内，中间留 notchWidth 的空档
- 通用音源（0.3.0）：MediaRemote 在 macOS 27 对第三方确实返回空（正在播歌时 mrprobe2 仍 INFO_COUNT=0），
  非网易云来源改成读 CoreAudio 的进程输出列表，实现见 Sources/DynamicIsland/Media/AudioActivity.swift
  - kAudioHardwarePropertyProcessObjectList → 逐个 process 对象读 kAudioProcessPropertyPID /
    kAudioProcessPropertyBundleID / kAudioProcessPropertyIsRunningOutput（常量在 SDK 的 AudioHardware.h）
  - IsRunningOutput=1 只代表"输出流开着"：剪映专业版空闲时也常驻 1。所以首轮扫描到的进程记为基线
    （since = .distantPast，永远不被选中），只有之后 0→1 的转变才算"真的开始播放"
  - 坑：基线标记必须按 pid 记下来（baselineMark），否则第二轮扫描（防抖满足后）会把基线进程当成 now，
    剪映就会一直霸占岛；第一版就是这么错的
  - 连续 2 轮（约 2 秒）都在出声才算数，滤掉系统提示音；com.apple.* 只认 activationPolicy == .regular
    的窗口应用（音乐/QuickTime/浏览器），跳过 controlcenter、assistantd 这类守护进程
  - 优先级：网易云在播 > 外部来源 > 网易云暂停中的曲目 > MediaRemote/空。外部来源拿不到曲目，
    NowPlaying.appName 非空 → LyricsEngine 直接清空歌词、不发请求，右栏只写「暂未找到歌词」，
    控件区换成「暂不支持控制这个应用」，进度条隐藏
  - 无 bundle 的 CLI 进程（afplay）用 proc_pidpath 取可执行文件名兜底，否则名字为空会被过滤掉
- 通用音源收口（0.3.1）：
  - 只认媒体 / 音乐软件：AudioActivity.mediaBundles 白名单（哔哩哔哩 com.bilibili.bilibiliPC、
    QuickTime、Music、Podcasts、QQ 音乐、Spotify、IINA、VLC、Chrome/Safari/Edge/Firefox 等），
    再用 LSApplicationCategoryType 是 music/video 兜底。剪辑（剪映 com.lemon.lvpro）、会议、
    语音都被挡掉；afplay 这类命令行工具也不上了
  - 标题来自窗口标题：AXUIElementCreateApplication → kAXMainWindow / kAXFocusedWindow / kAXWindows
    → kAXTitleAttribute，去掉「 - Google Chrome」这类尾巴，等于应用名就当没标题。
    AX 元素不能写 as? AXUIElement（Swift 报 conditional downcast will always succeed），
    要用 CFGetTypeID 判断 + unsafeBitCast，CFArray 里的元素用 Unmanaged.fromOpaque 取
  - 读窗口标题要「辅助功能」权限：AXIsProcessTrusted() 为 false 时第一次出现外部媒体会
    调 AXIsProcessTrustedWithOptions(prompt: true) 弹一次系统提示（点「打开系统设置」，
    在「设备控制和数据访问 / 辅助功能」里勾上 DynamicIsland；权限按签名身份记，重编译不用重给）。
    实测授权后 QuickTime 标题直接显示成文件名 long.wav
- 外部来源 UI：右栏只有一行「暂未找到歌词」，左列去掉「暂不支持控制这个应用」，只留封面 + 标题 + 音波

## 播放源切换 + DSH 任务面板（0.4.0）
- 播放源：MediaController.sources 由「网易云 + AudioActivity.recent（UserDefaults 存最近 3 个 bundleID）」拼成，
  当前源带 isCurrent；点击封面把 header 换成图标排（IslandHeroView.coverHidden 同时淡出封面/音波），
  选中后 selectSource(_:)：网易云走 CDP 恢复播放，外部应用只切显示（app.activate + preferredID 占位）
- **坑（最花时间）**：Combine 的 @Published 在 willSet 阶段发通知，所以在 netease.$state 的 sink 里同步读
  netease.state 拿到的还是旧值。rebuildSources 早期写成 `if netease.connected, netease.state.hasTrack`，
  导致 sources 永远是空数组（点封面没反应）。改用缓存下来的 latestNetease（sink 里先赋值再 recompute）
- DSH 任务面板：HarnessService 每 4s 扫 `~/.dsh/storages/session_projcache/sessions/*.json`，
  只在 mtime 变化时重解析（后台队列）。running = approvalState.turnOpen / turnBoundary.openTurnStartSeq 非空；
  进度 = todos 里 completed / total（0 条完成时不画空槽，改画 32% 宽的不确定脉冲条）；
  行数据来自 title.val / sessionStats.val.openStep.step / sessionListMetadata.val.lastPromptAt
- 进度条是 NSViewRepresentable + CALayer（TaskBoardView.TaskProgressBar），避免 SwiftUI 每帧重排

## 性能优化（0.3.2，2026-11-30 晚）
原先空闲也要吃 8.5% CPU、footprint 33 MB（峰值 189 MB），原因是每帧都在重算 SwiftUI：
- 音波原来用 TimelineView(.animation, 30fps) 驱动 4 根 Capsule，每帧重建 body + CA 提交。
  改成 WaveBarsView（NSViewRepresentable + 4 个 CALayer），动画交给窗口服务器：
  CABasicAnimation scale.y 0.3→1.0，每根 duration 0.5+index*0.09、timeOffset index*0.13、
  autoreverses + repeatCount .infinity；暂停时 removeAnimation 并把 scale 设回 0.3
- AudioActivity 原本每秒在主线程枚举 CoreAudio（34 个 process × pid / isRunningOutput ≈ 70 次 IPC），
  并在主线程跑 NSWorkspace/Bundle 查询和 AX 窗口标题。改成：主线程只留状态机，
  AudioScanner 在 scanQueue / axQueue 后台跑；扫描 1.5s 一次，标题 3 秒一次；
  categoryCache / iconCache / appNameCache 加 NSLock
- MediaRemote 在 macOS 27 上永远是空，去掉 3 个不会发的通知观察者和 1.2s 轮询，改 30s 兜底
- 网易云 CDP 轮询 0.5s → 1.0s（未连接时 2s 重连一次），封面缓存只留最近 20 首
- 进度插值只在展开时跑（MediaController.setActive），收起态 0 次/秒
- 悬停轮询 40Hz → 25Hz，指针没动且没有待执行动作时直接 return；屏幕通知回调改
  MainActor.assumeIsolated，不再每次建 Task
- 主色提取不再 tiffRepresentation 展开整张图，改成 CGContext 32×32 采样（峰值内存大降）
- 日历刷新 60s → 300s
结果：10 秒 cputime 增量 8.5% → 1.3%（收起）/ 1.9%（展开），footprint 33 MB、峰值 34 MB

## 唯一未决问题：网易云是否向 MediaRemote 上报
- 17:20 / 17:22 两次探针均返回 INFO_COUNT=0、IS_PLAYING=false，但当时没有任何曲目在播放，
  因此这不能证明被系统拦截，只能算"未验证"
- 开工第一步：让用户随手播一首歌，再跑 /tmp/mrprobe/probe 看 INFO_COUNT
  - >0 → 主通路成立，直接按 MediaRemote 做
  - 仍为 0 → 切方案 B：网易云是 CEF 应用，尝试调试端口 / AX API 读取曲目，或降级为"只管系统级播放器"
- 注意 MRMediaRemoteGetNowPlayingClient 系列签名不是 (queue, handler)，
  误按 PID 探测会抛 'Type mismatch, expecting MROrigin found OS_dispatch_queue_main'，别再踩

## 任务完成提示（0.4.1）
- 判断"任务完成"只能靠轮询会话缓存：HarnessService 每 4 秒扫一遍 projcache，
  记录每个会话这一轮开始跑的时间（runningSince），发现「上一轮 running、这一轮不 running」
  且已经跑了 ≥20 秒、30 秒内没报过，才回调 onTaskFinished
  - 20 秒下限是为了过滤缓存文件写入过程中的瞬时抖动（turnOpen 会短暂回 false）
  - runningSince 会随任务消失一起清理，否则删掉的会话会留一条永不触发的记录
- 提示面板 TaskToastController：NSPanel(borderless + nonactivatingPanel)，
  level = CGWindowLevelForKey(.statusWindow) + 2（必须比岛高 1 以上，否则被展开态盖住），
  isOpaque=false + backgroundColor .clear 才能让 SwiftUI 的圆角卡片透出桌面
- 定位：岛收起时贴刘海下方 12pt；岛展开时改到面板底部往下 10pt（读 IslandWindowController.shared.panelFrame），
  不然会正好压在正在看的媒体/歌词上
- 重复触发只换文字：标题放在 TaskToastModel（ObservableObject）里，面板和 NSHostingView 复用，
  每次 show 重置 4.2 秒的定时器
- 截图验证时合成鼠标不可靠，用 ISLAND_TOAST_TEST=1 起假提示；完整链路用
  在 projcache 里写一个临时 session json（turnOpen true → 等 25 秒 → 改 false）验证，验证完删掉


## 0.4.2 完成提示搬进岛内 + 媒体来源放开（2026-12-01 早）

### 任务完成提示改为岛内显示
- 删掉 0.4.1 的独立面板 TaskToastController（NSPanel 方案），提示画在岛自己身上：
  IslandViewModel.notice（IslandNotice）+ TaskNoticeView，位置在岛中央
- 岛收起时要临时长高到 440x94（topInset + noticeHeight 56）才能放下提示条：
  IslandWindowController 抽出 targetFrame(expanded:notice:) / animateFrame(...)，
  showNotice 走它，4.6 秒后 hideNotice 恢复原状；nil 与展开/收起两条路径共用同一套动画
- pollPointer 里 `guard !pinned, !noticeActive`，提示期间别被悬停逻辑把窗口收回去
- 提示出现时 hero 透明（heroOpacity），避免封面/音波和提示条叠在一起

### 封面去掉圆环
- IslandHeroView 的 cover 删掉 `.overlay(Circle().strokeBorder(...))`，只留 clipShape(Circle())
  收起态和展开态共用同一个 cover，两处一起生效

### 媒体来源：任何在出声的应用
- 删掉 AudioActivity 里的媒体白名单（mediaBundles / isMediaApp / categoryCache）。
  原因：哔哩哔哩.app 的 LSApplicationCategoryType 居然是 public.app-category.developer-tools，
  按分类判断根本不可靠；用户要的是"有声音就显示"
- 现在只剩两道过滤：① excludedBundles（自己、网易云走 CDP、com.apple.controlcenter/assistantd/
  audiomxd/mediaremoted/CoreSpeech/speech.synthesis）；② com.apple.* 必须是 .regular 策略的 App
- 基线机制保留：岛启动时已经在出声的进程记 .distantPast，永不自动选中（剪映常驻输出流）

### 优先级：谁在出声就用谁
- applyPriority 新顺序：手动选过的源 → 网易云在播 → 刚出声的应用 → 清空
- 删掉"网易云暂停中的曲目继续显示"这一档：没声音就要从岛上消失
- clearNowPlaying 统一收尾（preferredID/usingNetease/currentSourceID/nowPlaying 全部重置）
- 手动切到静音应用时给占位（"已切换 · 播放后显示内容"），6 秒没出声自动撤（placeholderWork）

### 坑：@Published 是 willSet 时机（这次又踩了一次）
- 现象：afplay 出声、AudioActivity 日志明明检测到了（since 已建），MediaController.applyActivity 却一次都不执行
- 根因：`AudioActivity.shared.$current` 的 sink 在 willSet 阶段触发，sink 里调 recompute() 再读
  `AudioActivity.shared.current` 拿到的还是旧值（nil），于是 applyPriority 走"没有声音"分支直接清空
- 修法：和 latestNetease 一样缓存 `private var latestActivity: AudioActivity.Source?`，
  sink 里先赋值再 recompute，applyPriority / rebuildSources 都读缓存
- 教训：任何"订阅 @Published 后回头读同一个属性"的代码都有这个风险，跨对象订阅尤其隐蔽


### 进度条末端发光点（0.4.3）
- DSH 任务面板里运行中那一行的进度条，末端加一颗 5pt 圆点：白蓝色填充 + 同色 shadow 当光晕
- 光晕用 CALayer 动画做呼吸（transform.scale 0.82↔1.18、opacity 0.55↔1.0，0.85s easeInEaseOut 往返），
  不做逐帧重算；点跟着 fill 末端走（确定进度按比例，未知进度落在 32% 脉冲条的末尾）
- 条高 3pt 但要放 5pt 的点，所以 TaskProgressBar 的 frame 从 3 改成 8、轨道在高度里垂直居中；
  空闲行不画条，自然也没有点


### 提示去掉胶囊（0.4.4）
- 用户嫌胶囊丑：任务完成提示不再套半透明圆角底 + 描边，绿色勾和文字直接排岛的黑色底上
- 改成单行：绿勾 17pt + 任务名 13pt semibold（lineLimit 1、minimumScaleFactor 0.85、layoutPriority 1）+ Spacer + 右侧「任务完成」10pt 白 0.34；左右内边距 20
- 岛临时长高的高度不变（topInset + 56），文字仍落在刘海以下区域的垂直中心


### 亮点改方形 + 白色渐变收尾（0.4.5）
- 用户要求"亮点方的、末端发白光渐变"：末端标记从 5pt 圆点改成 5x5 方块（cornerRadius 0），纯白 0.96 + 白色 shadow（radius 3.5）当光晕
- 新增 CAGradientLayer spill：铺在进度条最后 28pt 上，从左到右 white 0 → white 0.9，越靠末端越亮；透明处不遮住原有条形色
- spill 与方块同拍呼吸（0.85s 往返，opacity 0.72↔1.0 / scale 0.82↔1.18），仍全部走 CALayer，不逐帧重排
- 注意 CAGradientLayer 的 frame 要按 end 对齐右缘（x = end - spillWidth）；方块中心落在 end 上


### 进度条可点可拖（0.4.6）
- 原来的进度条只有 3pt 高、只在 DragGesture.onEnded 时 seek，实际很难点中、拖动也没反馈
- 改成 NSViewRepresentable（Island/ProgressBarView.swift，新建）：ProgressBarNSView 自己画 track/fill 两个 CALayer，整块 14pt 高都能收鼠标事件（条仍居中 3pt）
- mouseDown 立刻按点击位置画预览、mouseDragged 实时跟随手指、mouseUp 才真正 seek；resetCursorRects 给小手光标、acceptsFirstMouse 让非激活面板也能一次点中
- 坑：第一版用 @State + DragGesture 编译失败 —— 这台机器只有 Command Line Tools，没有 SwiftUI 宏，报 "external macro implementation type 'SwiftUIMacros.StateMacro' could not be found"。以后任何需要本地状态的交互都走 NSViewRepresentable 或 ObservableObject，别用 @State/@Binding
- 实测：点 20% 跳到 0:39（3:09 的 21%）、从 20% 拖到 88% 落到 2:49，歌词同步跳转


### 末端亮点定稿（0.4.7）
- 用户要求"亮点不要动、贴合末端、大小与末端一样"：去掉 0.4.5 的呼吸动画（scale/opacity 全删），光标不再跳动
- 亮点改成 barHeight × barHeight（3x3）的方块，右缘对齐进度条末端（position.x = end - barHeight/2），不再像之前那样中心压在末端、半截探出去
- 光晕 shadow 关掉，只留最后 28pt 的 white 0→0.9 渐变负责"发光"
- 放大截图确认：白方块与蓝条同高、紧贴条尾，没有任何动画或外溢


## 天气穿衣建议 + 气象预警（0.4.8）
- 穿衣建议（Weather/WeatherModel.swift 的 WeatherAdvisor.clothing）：按今天最低温分档（<0 羽绒/厚裤、<6 厚外套、<12 大衣或薄羽绒、<17 外套+长袖、<22 薄外套、<26 长袖或短袖、其余短袖短裤），再补「早晚温差大」（高温-低温 ≥10）、「带伞」（降水 ≥60% 或 WMO 雨类码）、「注意防风」（风速 ≥25 km/h）、「注意防晒」（高温 ≥30 且风小）
- 预警：新建 WeatherAlert（title/kind/level/issued + parse），从「XX气象台发布大风蓝色预警信号」里用「发布」后缀和「红/橙/黄/蓝色」拆出类型与等级
- 数据源：中央气象台 `https://www.nmc.cn/rest/findAlarm?pageNo=N&pageSize=200`，免 key、https 可用；接口不支持 province/city 过滤（带参数会返回 HTML 页面），所以顺序取 3 页（约 600 条）在本地按城市名 contains 匹配；90 秒节流防重复抓
- 定位地名：CLGeocoder 改用 `reverseGeocodeLocation(_:preferredLocale: Locale(identifier: "zh_CN"))` —— 不加时同一台机器会随机返回「武汉」或「Wuhan」；已有中文地名时不允许英文结果覆盖；IP 兜底 URL 加 `?lang=zh-CN`
- 右列指标行改成固定列宽 38/38/64/34：之前「10 km/h」在等宽四列里挤压右边的「降水 0%」，截图里两列叠在一起
- 调试钩子：`ISLAND_ALERT_CITY=洛阳` 可以指定任意城市验证预警展示（正常不设置时按定位城市）
- 验证截图：/tmp/w_norm.png（武汉无预警 → 今天穿 大衣或薄羽绒 · 早晚温差大）、/tmp/w_alert.png（洛阳 → 大风蓝色预警 08:46 发布）



## 天气改用系统「天气」App（0.5.0）
- 用户要求「天气信息完全用电脑官方软件的信息」：WeatherKit 这条路走不通 —— 自签名 + 手写 com.apple.developer.weatherkit entitlement 后进程直接被 SIGKILL（Killed: 9）；WeatherKit REST 裸调 https://weatherkit.apple.com/api/v2/... 返回 401 {"reason":"MISSING JWT"}；系统天气的 URLCache（~/Library/Containers/com.apple.weather/.../Cache.db + fsCachedData）里是 Apple 私有二进制，strings 只有 attribution URL，解析不了
- 可行路线：读系统「天气」App 的辅助功能树。新建 Weather/WeatherAppReader.swift（后台队列阻塞读，最多 32 轮、前 12 轮 250ms 后 600ms），DFS 2000 节点上限、depth < 16、跳过 AXMenuBar/AXMenu/AXWindow 等
- 坑 1（窗口实例）：`open -gj -a Weather` 复用已有实例时，系统天气会停在一个「没有窗口」的状态 —— kAXWindowsAttribute 返回的是 App 自身（role=AXApplication），System Events 也报 window 1 无效，但 CGWindowList 里窗口其实存在（名字是城市名）。改成 `open -n -gj -a Weather` 起新实例就有正常 AXWindow（role=AXWindow、5 个子节点），且 -g -j 保证 frontmost 还是 DeepSeek Harness；同时记住 ownedPid，失效就 terminate 重开，避免实例越积越多
- 坑 2（捕获组）：firstMatch 返回的数组不含整段匹配，dayRegex 有 4 个括号组，判定却写成 match.count == 5 → days 永远为空（日志里 weather ready ... days=0），改成 == 4
- 解析：summary 正则匹配「武汉市, 19摄氏度, 晴, 最高：24摄氏度, 最低：14摄氏度」；day 正则匹配「今天, 大部晴朗无云, 最高温24，最低温14」与「星期三, 微雨, 降雨概率75%, 最高温19，最低温16」；指标按前缀「体感温度、」「湿度、」「风、」（风速为风力N级）「降水、」；预警 = 文本含「预警」和 红/橙/黄/蓝色 且 ≤60 字
- WeatherService 删掉 CoreLocation / ipwho.is / Open-Meteo / nmc.cn 全链路，改成 30 分钟 Timer + 首次立即读；已有数据时读取失败只打日志不清空面板；Info.plist 去掉 NSLocation* 说明（不再定位）
- WeatherPanelView：风速显示「N 级」、降水显示 "%.1f mm"、失败文案改成「数据来自系统「天气」App，请确认已添加当前位置」
- 实测（ISLAND_SECTION=weather 钉住）：日志 `weather ready place=武汉 now=19° days=5`，截图显示 武汉 / 19°C 晴 / 今天 24° 14° 大部晴朗无云 / 5 天折线 + 图标 / 体感 21° 湿度 62% 风速 2 级 降水 0.0 mm / 今天穿 外套 + 长袖 · 早晚温差大，与系统天气 App 显示一致
- 已知：预警只在系统天气自己显示预警横幅时才有；系统天气没窗口时首读会重开实例（约 2–7 秒）

## 0.5.1 文案微调（2026-12-01）
- 天气面板穿衣建议前缀「今天穿」→「今天宜穿」，更贴合建议语气（WeatherPanelView.swift 第 194 行）；README 同步

## 0.5.2 网易云在播但岛空（2026-12-01）
- 现象：网易云在放歌，岛却回到「还没读到正在播放的歌曲」
- 根因：网易云播放条 DOM 改版，`.main-title` 里多包了一层 div，`innerText` 返回空串（标题实际在 div 的 `textContent` 里），snapshotJS 取到空 title → hasTrack=false → MediaController 清空
- 修法：snapshotJS 改用 textContent（优先 `.main-title > div`，避开同级 VIP 标签），歌手同样用 textContent；换行用 split(String.fromCharCode(10)).join(' ') 规整
- 验证：CDP 回读 `{"title":"热爱调频物语","artist":"艾热 AIR","playing":true,"dur":240,"mode":"shuffle"}`；重启岛后展开态显示封面、标题、歌手、歌词与控件


## 0.5.3 媒体白名单 + 暂停停留 + 切换淡入（2026-12-01 中午）
- 用户要求「上岛的媒体软件只包括音乐软件以及视频软件，暂停了就停留不要自动播放，弹出其他媒体源的动画丝滑一点」
- 白名单：AudioScanner.mediaBundles = Apple Music / QuickTime / TV / Podcasts / QQ音乐 / Spotify / IINA / VLC / 哔哩哔哩 / 酷狗 / 酷我 / 五种浏览器；白名单之外再读宿主 App Info.plist 的 LSApplicationCategoryType 是否为 public.app-category.music / video 兜底；剪映（com.lemon.lvpro）、会议、语音备忘录不再上岛。注意哔哩哔哩的 LSApplicationCategoryType 竟是 developer-tools，视频客户端只能靠白名单
- 暂停不再消失：applyPriority 在「正在出声的应用」之后补一档「网易云有曲目但暂停」→ applyNetease(state)（rate=0），岛停在暂停画面；selectSource 删掉选回网易云时的 togglePlayPause，选源只切显示
- 空状态文案：左列「暂未播放」+「刷新」（原「还没读到正在播放的歌曲」+「重新检测」），右栏「暂未获取歌词」
- 切换淡入：ExpandedIslandView 用 mediaIdentity / lyricIdentity 给左右两栏加 .id + .transition(.opacity) + .animation(.easeInOut 0.22)；IslandRootView 给展开层和 hero 加 .transition(.opacity) 与 0.2s 动画；IslandHeroView 封面按「歌名|歌手」换 id 交叉淡入
- 验证：afplay（无 bundle、不在白名单）出声时岛仍停在网易云的暂停曲目；QuickTime 播放 tone8.wav 时切到 QuickTime 图标 + 文件名，退出后回到暂停的网易云；截图 /tmp/w13_afplay.png、/tmp/w13_qt.png、/tmp/w13_back.png


## 0.5.4 歌词整体上移（2026-12-01 中午）
- 用户：「歌词可以整体往上移动一点」
- LyricsPanelView 新增 `focusAnchor = UnitPoint(x: 0.5, y: 0.43)`，四处 scrollTo 的 anchor 从 `.center` 改用它（换行时一次 + onAppear 三次补滚）；当前行落在视口 43% 高度，整块歌词上移约 10pt，上下渐变遮罩与自动滚动保持不变
- 验证：截图 /tmp/lyric_raise2.png，高亮行位于右栏中线略上方，上 2 行、下 3 行仍可见


## 0.5.5 删掉导航里的 AI 占位按钮（2026-12-01 中午）
- 用户：审查里提到的 sparkles 永久禁用按钮「这个删掉」
- IslandNavBar.swift 删除 `NavIconButton(icon: "sparkles", help: "AI 查看（即将上线）", enabled: false)`，右耳只剩隔空投送 + DSH 任务两个按钮，居中排布；顶部注释与 README 导航说明同步
- 影响面：导航右组少一个图标，耳宽 116pt 内 2×28+5=61pt，两侧留白更宽，不再有「点了没反应」的死按钮

## 0.5.6 网易云「有歌无歌词」（2026-12-01 下午）
- 现象：网易云在播、岛上有歌，右栏偶尔没有歌词；点名歌曲「酒歌」RANZER叶润泽 / GAI周延
- 根因：`/api/search/get` 用「标题 + 完整歌手」搜不到这首歌（limit 6/20/30/50 都没有），`bestMatch` 又是标题一致即 10 分、歌手只加分，无正确条目时就拿同名其他歌或直接无歌词；此外空结果写进了 cache，一次失败会一直无歌词
- 修法：`NetEaseClient.search` 改用 `/api/cloudsearch/pc`（limit 50，解析 `result.songs` 的 `id`/`name`/`ar`/`dt`），失败或空结果回退旧 `search/get`；`bestMatch` 在歌手非空时要求艺人匹配（拆分 `/、,&;；，`，normalize 后双向 contains），标题完全一致优先、包含次之；`LyricsEngine` 依次尝试「标题 + 完整歌手」→「标题 + 第一位歌手」→「标题」，命中即停；空结果不再写 cache；`ISLAND_DEBUG=1` 时输出搜索查询、命中 id、歌词长度
- 实测：`酒歌` 完整查询返回 50 条仍无正确条目，自动回退「酒歌 RANZER叶润泽」命中 id=2726937067（86 行可用歌词）；`天地` 直接命中 id=3399428902（73 行）；截图 /tmp/lyrics_fix_jiuge2.png、/tmp/lyrics_fix_1.png

### 收起态任务条
- 用户要求「如果 AI 现在有任务在跑，就向下拓展收起态，左侧写任务名，把光线进度条设置在最下方」
- 收起态高度 64pt：ScreenGeometry.collapsedFrame 增加可选 height；IslandViewModel.collapsedTaskHeight=64、taskActive；HarnessService 暴露 hasRunningTask / primaryRunning；IslandWindowController 订阅 $tasks，applyTaskActivity 决定窗口高度；IslandRootView 在 hero 之后插入 CollapsedTaskView（蓝点 + 任务名 + 右侧「运行中」）
- 底部进度条用 AppKit 的 CollapsedTaskBarView（CALayer track/fill + 白色渐变 + 3×3 方块亮点）叠在 host 之上。踩坑：SwiftUI 内容在收起态窗口底部 8pt 完全不渲染 —— NSViewRepresentable、纯 SwiftUI GeometryReader、红色 Rectangle、底部 overlay 三色带全部无效，但给整个 CollapsedTaskView 加红底却能铺满；最后改用 AppKit 子视图立即显示
- 展开态、完成提示期间隐藏任务条；任务结束窗口缩回收起高度
- 验证：窗口从 300×38 变 300×64（/tmp/wininfo），标题行与底部蓝条 + 末端白光可见（/tmp/taskbar_real1.png）；展开态截图 /tmp/lyrics_fix_jiuge2.png 底部无任务条

## 0.5.7 收起态多任务、圆角端点、批准限制（2026-12-01 傍晚）
- A 圆角端点：CollapsedTaskBarView 的 spill 渐变加 cornerRadius 1.5 + masksToBounds；TaskBarLayerView（展开面板）的 spill 同样处理。track/fill 原本就是胶囊；末尾 3×3 白色方块按 0.4.7 的决定保持方形
- B 多任务折叠虚影：IslandMetrics.collapsedTaskStackHeight=72，IslandViewModel.taskExtraCount；CollapsedTaskView 增加 extraCount，ZStack 里在主任务卡后面叠最多两层 RoundedRectangle（白 0.022/0.034 填充 + 白 0.045 描边，offset y 3/6，trailing 25/32），右侧显示「还有 N 个」；窗口高度按 extraCount 在 64/72 间切换
- 展开态提示：IslandRootView 在 notice 非空时把 ExpandedIslandView 的 opacity 设 0、allowsHitTesting false，只留提示，避免完成提示压住任务行；窗口不再被压成 94 高（showNotice 用 model.expanded）
- C 批准入口调研：DSH approval 是浏览器端 plugin 的 PendingApproval（answer('allowed-once'|'rejected')），待批准请求由运行中的 Remote Event 投影，不写 journal，也不在 session_projcache 的 approvalState 里（那里只有 policy/turnOpen，本机所有会话 policy=never）；DSH 本地 GUI 60092 需要 dsh web 启动 URL 里的 token，外部进程拿不到，没有安全可调接口
- 因此岛上只在任务面板底部写「需要批准时请到 DSH 窗口操作」，不伪造允许/拒绝按钮；等 DSH 提供 host 级本地 RPC 再接
- 验证：/tmp/taskbar_057_single.png（300×72，主任务 +「还有 1 个」+ 两层虚影 + 圆角进度条）、/tmp/tasks_panel_057c.png（两行运行中 + 审批提示）、/tmp/tasks_notice_057b.png（展开态提示干净浮在黑底上，窗口保持 440×194）；展开态无底部任务条

## 0.5.8 贴底通栏进度条、顶部反向圆角、任务点击跳 DSH（2026-12-01 晚）
- 用户要求：进度条紧贴下边界、长短与左右界紧贴；岛上面与屏幕边界之间做反向圆角（下面圆角顺时针转 180°，并与物理刘海圆角对齐）；删掉「需要批准时请到 DSH 窗口操作」；点收起态/展开态的进行任务跳到 Harness 界面
- 顶部形状：IslandSurfaceShape 改成「上沿满宽 + 向内凹的二次曲线肩 + 竖直侧边 + 下方外凸圆角」；surfaceBleed=14，窗口比岛体每侧宽 14，顶部形成类似垂在屏幕下的唇边；下圆角 collapsedCorner=expandedCorner=10（按常见刘海的约 10pt 取，未实测物理刘海半径）
- 窗口几何：展开 468×194（岛体 440 居中，X=621）、收起 328×38/64/72（岛体 300，X=691）；注意 SwiftUI 内容在窗口左右各被裁约 6pt（探针确认裁切在 clipShape 外），所以 14pt 外扩只有约 8pt 可见唇边；窗口背景改为 clear，黑色由 SwiftUI 的 IslandSurfaceShape 填充并 clipShape
- 底部进度条：CollapsedTaskBarView 的 inset 从 18 改为 0、barHeight=3、y=0，frame 改成 x=14、宽 300、高 3（autoresizing min/max），track/fill/spill 通栏贴底；新增 CAShapeLayer mask，按底角 10 的圆弧裁掉左右下角，左右端点跟着圆角收圆。TaskBoardView 里的 spill 也加了 cornerRadius 1.5
- 删审批提示：TaskBoardView 底部 lock.shield + 「需要批准时请到 DSH 窗口操作」整段删除；0.5.7 的 approval 调研结论仍成立，没有安全外部 RPC，不伪造按钮
- 任务点击：新增 Harness/HarnessLink.swift，dsh://open + NSRunningApplication(bundleIdentifier: com.deepseek.dsh).activate(options:[.activateIgnoringOtherApps,.activateAllWindows])；TaskBoardView 的运行中任务行加 contentShape + onTapGesture，CollapsedTaskView 增加 onTap
- 收起态首击：nonactivating panel + hover 展开会把点击吞掉；新增 CollapsedTaskHitView（NSView，acceptsFirstMouse=true）盖在任务行上，controller 在 syncTaskBar 里定位到 (14, targetHeight - topInset - 18, 宽 300, 高 18)
- 任务行不再响应 hover 展开（之前延迟 0.22s 仍会在点击前展开，0.7s 后的点击会穿透到下层 Finder）；现在指针在任务行上时 pollPointer 直接返回，点击由命中层 + NSEvent 本地 monitor 兜住，悬停封面等任务行以外区域才展开
- 另一个坑：命中层最初用 container.bounds.height 定位，窗口 38→72 动画期间 bounds 还是旧值，frame 算成 y=-17.5 跑到窗口外；改成用目标高度 collapsedTaskHeight ?? 64
- 验证：展开态点任务行前台 DeepSeek Harness；收起态停留 0.0/0.7/1.5 秒后点 (800,47)，三次都切到 DeepSeek Harness；悬停封面仍能正常展开；收起 328×72 截图 /tmp/final_collapsed_058.png（唇边 + 两层虚影 + 贴底蓝条）、展开音乐 /tmp/final_expanded_058.png、任务面板 /tmp/final_tasks_058.png；截图归档 docs/island-taskbar.png、docs/island-music.png、docs/island-tasks.png 与 island-harness/assets
- 版本 0.5.8 / build 23；Info.plist 同步


## 0.5.9 物理刘海式轮廓（2026-12-01 晚）
- 用户反馈 0.5.8 的顶部唇边仍不对，随后发来物理刘海实拍照片：「上下界就做成这样子啊，大小和之前一样就是边界、圆角做成这样」
- 最终轮廓按物理刘海做：上沿与岛体同宽、平直贴屏幕顶；左右两侧竖直；只保留下面两个角的外凸圆角（10pt）。IslandSurfaceShape 不再画顶部内凹肩/外扩唇边，改为「左右各内缩 surfaceBleed 的矩形 + 下角圆角」
- surfaceBleed 保持 10，但含义从「唇边外扩」改成「窗口左右透明边」：窗口仍比黑色岛体宽 20，黑色岛体 300/440，窗口 320/460；任务条 x=10、宽 300，正好贴住岛体
- 关键坑：macOS 会给窗口自身加圆角遮罩，顶部两角在窗口服务器层就被切掉，SwiftUI 里把 frameView.layer.cornerRadius 设为 0 也无效。窗口顶部增加 surfaceOverhang=60 的透明外延，把系统圆角移到屏幕外；窗口 y 仍按可见内容高度算，host 高度 = 窗口高 - 60 并贴窗口底部。外延加到 60 后顶行 alpha 才完整覆盖 320pt 宽
- 验证：收起 300×72 截图 /tmp/notch_style.png（上沿齐平、两侧竖直、下角 10pt、底部蓝条贴底）；展开 440×194 截图 /tmp/notch_exp.png（内容不裁切，上沿齐平）；点任务行仍切到 DeepSeek Harness
- 版本 0.5.9 / build 24；README 贴屏过渡段同步改写

## 0.5.10 上沿圆肩与收起态多任务轮播（2026-12-01 晚）
- 用户 m07391：「上沿也做一下过渡。如果有多任务运行收起态的界面就循环播放各个任务」
- 上沿过渡：IslandSurfaceShape 增加 topFlare=7、topShoulder=12。上沿从 body 左右各向外多画 7pt，再用二次曲线在 12pt 高度内收进竖直侧边；外扩部分落在窗口的 10pt 透明边里，黑色岛体仍是 300/440 宽。实测顶行黑宽 618px（309pt），可见每侧约 4.5pt（窗口/抗锯齿吃掉约 2.5pt），截图 /tmp/top_shoulder7.png、/tmp/top_expanded7.png
- 多任务轮播：IslandViewModel 增加 displayedTask、taskCycleIndex；Controller 保存 runningTasks，3.8s Timer（tolerance 0.4，common mode）只在「运行中任务 >1、收起态、无完成提示」时走，展开/提示/剩一条时停。applyTaskActivity 先按当前 displayedTask.id 定位再设置，避免刷新时跳回第一条；CollapsedTaskView 用 .id(task.id) + .transition(.opacity)，进度条 update(animated:) 走 0.32s easeInEaseOut
- 窗口动画保护：syncTaskBar 的 settled 同时校验 panel 宽和高，窗口从 64 长到 72 的动画期间不会提前露出任务条；animateFrame 的 completion 改到 MainActor Task 里再 sync
- 验证：临时复制 session_projcache 造第二个运行任务，/tmp/cycle_contact.png 记录 2s 总设计、4/6s dsh-Mac-island、8/10s 总设计、12s dsh-Mac-island，标题和底部进度同步切换；删除临时文件后 5s 回到单任务，窗口 320×124（host 64），标题不再轮播；展开态 460×254 内容不裁切
- 版本 0.5.10 / build 25；README 贴屏过渡、任务条轮播、任务面板说明同步更新；docs 截图随发布更新

## 0.5.11 媒体源列表弹出时序（2026-12-01 晚）
- 用户 m07683：「媒体源列表的弹出丝滑一点，像唱片向右划一样」
- ExpandedIslandView 的 header 重构成「透明封面点击区 + ZStack(titleBlock/sourcePicker)」：封面不再被 picker 替换，而是一直作为当前唱片；其他播放源只画图标，从唱片右侧滑出，不再用 if/else 硬切
- 动画时序：展开时标题先以 0.12s easeOut 淡出并右移 10pt，源列表延迟 0.05s 以 spring(response 0.42, damping 0.86) 滑入，每个图标再按 0.035s 错开；收起时源列表 0.16s easeIn 先退回，标题延迟 0.1s 再回来。删掉 header 的全局 animation，避免弹簧把文字和图标绑在一起提前交叉
- IslandHeroView 删除 coverHidden 与封面 opacity，封面始终可见；IslandRootView 移除对应参数
- 验证：screencapture 录 /tmp/seq_close.mov、/tmp/seq_open.mov，AVFoundation 抽帧 /tmp/seqc_*.png、/tmp/seqo_*.png；展开 t≈0.5 标题在场、t≈0.6 图标滑出、t≈0.7 到位，无文字重叠；收起 t≈0.6 图标退、t≈0.7 标题回来。截图 docs/island-picker.png 更新为源列表展开态
- 版本 0.5.11 / build 26；README 播放源切换说明同步

## 0.5.12 完成提示点击跳到对应会话（2026-12-01 晚）
- 用户 m07978：「提示任务完成时点击其就可以自动跳转对应会话」
- DSH 桌面端没有会话级深链：dsh://open 只 focusPrimaryWindow，Web bundle 没有 session 路由；dsh-app:// 只在 app 内部使用，外部拿不到 host token
- 改用 macOS 辅助功能：HarnessLink.openSession(title:lastActive:) 先 focus()，0.35s 后 selectSession；在 DSH 的 AX 树里找 AXOutline（描述「会话」或含 sessionRow 类），遍历 AXRow，优先 AXDOMClassList 含 sessionRow，排除 projectRow；标题 normalize 去掉「进行中 / 等待中 / 已完成 / 运行中 / 空闲」前缀、「N 个自动化任务」和末尾相对时间，按 exact → 省略号/前缀 → 唯一 contains 匹配，同名多行按相对时间与 lastActive 的差排序，最后 AXUIElementPerformAction(kAXPressAction)
- 没有辅助功能权限时只聚焦 DSH 主窗口并弹一次系统授权提示；本机已授权，新机器第一次点会弹
- UI：TaskNoticeView 增加 onTap 与右侧 chevron.right，整条 56pt 提示可点；IslandNotice 增加 lastActive，showNotice(title:lastActive:) 传递；IslandWindowController.openDisplayedTask() 统一处理收起任务条、命中层和点击兜底；任务面板运行中的行也改为 openSession
- 观察到一次点击可能触发两次 onTap（两条 session jump 日志同一时刻），openSession 对同标题 0.5 秒内去抖，避免重复 AX press；去抖后单次点击只产生一条日志
- 验证：点收起态任务行 → session jump: title=dsh-Mac-island press=0，DSH 前台；点完成提示（即使提示动画中）→ DSH 窗口标题变成「总设计 — DeepSeek Harness」，左侧总设计高亮；截图 docs/island-toast.png
- 版本 0.5.12 / build 27；README 完成提示、任务面板、任务条和辅助功能权限段同步

## 0.5.13 收起态多任务轮播放慢到 6 秒（2026-12-01 晚）
- 用户 m08333：「收起态每 3.8 秒循」→「6秒吧，现在太快了」
- IslandWindowController 增加 taskCycleInterval = 6.0，收起态多任务轮播 Timer 从 3.8s 改为 6s（tolerance 0.4 不变），其余轮播逻辑不变
- 版本 0.5.13 / build 28；README 两处轮播间隔同步为 6 秒

## 0.5.14 代码审查与内存收缩（2026-12-01 晚）
- 用户 m08358：「现在审一遍代码看有没有bug，然后精简一下，不要影响任何功能，收缩一下运存。」
- 审查结论：0.5.13 空闲 footprint 35.4 MB（ps RSS 116 MB）主要是启动即创建 EKEventStore/读日历；封面缓存最多 20 张网易云 1000×1000 原图（最坏约 80 MB），LyricsEngine 缓存无上限；WeatherAppReader 把用户实例记成自己的、读完不退出，隐藏 Weather 曾占 282 MB；MediaController clamp 恒等于 elapsed；另有若干死代码
- CalendarService：store 改 lazy，IslandWindowController.show() 不再在启动时 start，只有点日历 tab / ISLAND_SECTION=calendar 才创建 store 并申请权限；启动不再读日历
- NeteaseBridge：封面下载用 ImageIO 下采样到最长边 384px，coverLimit=4，LRU 去重、当前封面移队尾；coverRequests 防重复下载
- LyricsEngine：cacheLimit=30 + cacheOrder LRU；空结果只删当前 key；删除只写不读的 inFlight；缓存命中/空标题时补 loading=false，避免快速切歌停在加载态
- WeatherAppReader：ownedPid 改 spawnedPid；只把 open -n 新拉起的实例记为自己的；读完 defer releaseSpawnedWeather()，只退出自己拉起且不在前台的实例；用户自己的 Weather 实例不设所有权、不终止；usableInstance 先找有 AXWindow 的实例，spawned 优先
- MediaController：elapsed = duration > 0 ? min(elapsed,duration) : elapsed，修掉恒等 clamp
- 删除死代码：ExpandedIslandView.artwork / PlayingBars、TaskBoardView.glowSize、HarnessService.hasRunningTask、Controller 未用的 calendar 属性
- 验证：干净启动窗口 320×124，X=695，Y=-60；启动日志无 calendar store；ISLAND_SECTION=calendar 时才出现 store 并正常显示 12 月月历（截图 /tmp/audit_calendar.png）；天气板块日志 weather ready place=江夏区，自己拉起的 Weather 读完退出，用户手动打开的 Weather pid 66841 在读取前后都存活（before=after=66841）；连续切 24 首歌封面/歌词正常，footprint 44–45 MB 后趋缓；空闲 footprint 18.4 MB、RSS 73.6 MB（0.5.13 为 35.4 MB / 116 MB），峰值 18.6 MB
- 版本 0.5.14 / build 29；README 天气所有权、日历首次点击、内存说明同步

## 0.5.15 四角圆角、更矮的面板与 Open-Meteo（2026-12-01 晚）
- 用户 m08838：「4个圆角可以圆一点，贴合苹果产品的圆角弧度。展开态的岛的高低可以矮一些」；「Open-Meteo + CoreLocation 这个试一下」；并采纳「封面色只做边缘柔光和导航选中点」+「饱和度 0.45–0.8、亮度 0.65–0.95，低于对比度回退 #70AEF7」
- 轮廓：IslandSurfaceShape 从「上沿外扩圆肩 + 只圆下角」改成 RoundedRectangle(.continuous) 的四个连续圆角；收起 18pt、展开 24pt；删除 topFlare/topShoulder。顶部两角现在会露出壁纸，这是四角圆角的直接结果；10pt 透明边和 60pt 顶部外延不变
- 高度：expandedHeight 156→144，展开面板可见高度 181.5pt；天气折线 56→48、上下 Spacer 6→4，日历行高 16→14，任务面板 3 行仍不裁切
- 天气：新增 Weather/OpenMeteoWeatherProvider.swift，CoreLocation 取一次当前位置（requestWhenInUseAuthorization），反查区名后请求 Open-Meteo；接口取 current 温度/体感/湿度/风速/降水/天气代码和 future 5 天，18s 总超时，每个 host 6s；WeatherService 先走 Open-Meteo，成功 source=open-meteo，失败才回退 WeatherAppReader（source=weather-app）；30 分钟刷新
- 大陆网络下 api.open-meteo.com 的 A 记录 51.81.167.44 直连超时，historical-forecast-api.open-meteo.com/v1/forecast 返回同一套 current + 5 天数据，所以 forecastHosts 先放 historical-forecast，再回落官方 api 域名
- Info.plist 增加 NSLocationUsageDescription / NSLocationWhenInUseUsageDescription（「用当前位置获取天气」）；首次定位会弹系统授权，拒绝后自动回退系统天气
- 封面色：MediaController.dominantColor 灰封面阈值 0.12、饱和度 clamp 0.45–0.8、亮度 0.65–0.95；按 WCAG 线性亮度算黑底对比，低于 0.10 先提亮、仍不够回退默认蓝 #70AEF7；RootView 在黑形上叠 1.2pt 封面色渐变描边（顶部 10%→底部 1.5%），NavBar 选中胶囊用 accent 14% 而不是纯白。天气折线、日历选中态、任务进度条继续用各自语义色，不跟封面
- 验证：天气日志 weather ready source=open-meteo place=江夏区 now=17 days=5，pgrep Weather 为空；展开窗口 460×242（X=625 Y=-60，可见 181.5pt），收起 320×124（X=695 Y=-60）；四角圆角、媒体/日历/任务/收起四页截图均无裁切；封面边缘柔光与封面色导航胶囊可见
- 版本 0.5.15 / build 30；README 改为四角圆角、Open-Meteo 优先、辅助功能只用于回退天气和会话跳转

## 0.5.16 上沿恢复贴屏旧肩线（2026-12-01 晚）
- 用户 m09217：「上边界的两个圆角保持之前的形状啊」；0.5.15 的四角 RoundedRectangle 把顶部两角也裁圆了，需要收回
- IslandSurfaceShape 改回混合轮廓：上沿 move(left-flare,0) → line(right+flare,0) → quad 到 (right,shoulder)，flare=min(7,max(0,bleed-1))、shoulder=min(12,h/3)；左右竖直；下面两个角用 cubic 连续圆角（控制点 0.78r，半径收起 18pt / 展开 24pt），不再用 RoundedRectangle
- RootView 三个调用改为 bottomRadius: surfaceCorner；顶部不再露出壁纸；10pt 透明边与 60pt 顶部外延不变
- 验证：收起 320×124、X=695、Y=-60；展开 460×242；顶部外沿 7pt、肩线 12pt，下面 18/24 连续圆角；媒体/天气/日历/任务页面无裁切
- 版本 0.5.16 / build 31；README 轮廓段同步

## 0.5.17 更矮的展开态与苹果式上端凹圆肩（2026-12-01 晚）
- 用户 m09421：「展开态再矮一点，上端圆角的弧度要和苹果的产品的弧度吻合，方向不变」
- 高度：expandedHeight 144→134，展开可见高度 171.5pt（窗口 460×232）；媒体、天气、日历、任务四页逐一检查，未裁切，天气 5 天最低温仍完整
- 上沿：保持贴屏外扩的凹肩方向；topFlare/topShoulder 7/12→9/9，顶部改用三次贝塞尔（控制点 0.78，和下面连续圆角同一比例），让肩线更接近苹果的连续圆角；10pt 透明边与 60pt 顶部外延不变
- 验证：展开 460×232、X=625、Y=-60；收起 320×124、X=695、Y=-60；截图 /tmp/final_media_134.png、/tmp/short_weather_078.png、/tmp/final_calendar_134.png、/tmp/final_tasks_134.png、/tmp/final_picker_134.png、/tmp/final_toast_134.png、/tmp/final_collapsed_134.png
- 版本 0.5.17 / build 32；README 的 181.5/144 同步为 171.5/134

## 0.5.18 任务进度条无 todo 时来回滑动（2026-12-01 晚）
- 用户 m09544：「进度条需要移动啊不能一直不动」
- 原因：HarnessTask.progress 在 total==0 或 completed==0 时返回 nil；收起/展开进度条都按 32% 固定段画，只有 4s 轮询到新数据才重绘，长任务看起来一直卡在同一位置
- TaskBarLayerView / CollapsedTaskBarView：把 fill / spill / glow 收进 segment 容器；progress 为 nil 且 running 时 segment 沿轨道来回滑动（展开 2.2s、收起 2.4s，autoreverse + easeInEaseOut），末端亮点跟着走；有 todo 时仍按 completed/total 画确定比例
- 验证：收起态截图 /tmp/bar_frame1.png、/tmp/bar_frame2.png 间隔 0.8s，蓝段从轨道右侧移到左侧；展开任务页 /tmp/taskbar_frame1.png、/tmp/taskbar_frame2.png 同样移动；任务名、步骤、其余三行未变化
- 版本 0.5.18 / build 33；README 任务进度与收起态任务条两处补充「无 todo 时来回滑动」

## 0.5.19 撤回封面色跟随与颜色约束（2026-12-01 晚）
- 用户 m09634 引用 0.5.15 的「边缘柔光 + 导航选中胶囊 14% + 饱和度/亮度约束」后说「这个算了，回到之前的版本吧」
- 恢复 0.5.14 的 accent 行为：MediaController 删除 defaultAccent、luminance 和取色失败回退；dominantColor 回到灰封面阈值 0.08、饱和度 min(1,max(s*1.15,0.55))、亮度 min(0.95,max(b,0.78))；收起态音波仍用封面主色
- IslandRootView 删除 1.2pt 封面色渐变描边；IslandNavBar 删除 accent 参数，选中胶囊恢复白色 10%；ExpandedIslandView 不再传 accent
- 保留 0.5.15 之后的其他内容：Open-Meteo、134 高度、贴屏上沿与 18/24 下角、0.5.18 的进度条来回滑动
- 版本 0.5.19 / build 34；媒体/天气/日历/任务/播放源选择器截图重新归档

## 0.5.20 天气板块文字排版适配（2026-12-01 晚）
- 用户 m09820「天气板块的文字排版适配一下」
- 左列：地点 12pt semibold、未来 5 天 9.5pt；日标签 9.5pt，最高温 11.5pt / 最低温 10pt 并等宽数字；折线 48→42pt、上下 spacer 4→2pt、日行间距 3→2pt，给字号放大留出空间
- 右列：当前温度 42pt thin、°C 13.5pt、天气图标 20pt、天气文字 11.5pt；今日高低温拆成「今天 / 24° / 11° / 大部晴朗」三级；穿衣建议「今天宜穿」9.5pt 灰、内容 10pt 中黑；四项指标从固定宽度 38/38/64/42 改为等宽四列，9pt 标签 + 12pt 等宽数字，顶部加 0.5pt 分隔线
- ExpandedIslandView 天气板块底部 padding 12→5pt，配合缩短的折线让最低温和指标行不贴住岛的下边缘；其他板块仍是 12pt
- 验证：/tmp/weather_type3.png、/tmp/weather_bottom3.png，最低温和四项指标完整不裁切；地点、日期、温度、统计列基线对齐
- 版本 0.5.20 / build 35

## 0.5.21 下方两角统一 26pt（2026-12-01 晚）
- 用户 m09933「都换成26」
- IslandViewModel 的 collapsedCorner / expandedCorner 从 18 / 24 统一为 26；IslandSurfaceShape 仍是控制点 0.78 的三次贝塞尔连续圆角，只改半径；上沿 9 / 9 的外扩凹肩不变
- 底角变大后，贴底任务进度条的 mask 自动按 26pt 裁切，没有改布局、字号或内容
- 验证：展开 460×232、收起 320×124，X=625 / 695、Y=-60；天气、日历、任务、媒体、播放源截图均无裁切，收起任务条两端跟着 26pt 圆角收圆
- 版本 0.5.21 / build 36；docs 截图同步

## 0.5.22 日历节日/节气、天气精简、再矮面板与真实进度（2026-12-01 晚）
- 用户 m10555：日历加入假期、节气；删掉天气「今天 x/y 度 大部晴朗」；展开态整体再矮一点；进度条要和真实工作进度相当，不要左右动
- 日历：新增 Calendar/ChineseCalendarMarks.swift，离线用 Meeus 太阳黄经算 24 节气，用系统 Chinese Calendar 判春节/除夕/元宵/端午/中秋/重阳/腊八，再补元旦/劳动节/国庆节，清明同时按节日和节气标记；月历日期节日用橙色、节气用蓝色，右栏顶部列出当月最多四个「节日/节气 M/d」，选中日标题追加名字
- 天气：删除右栏「今天 高/低 天气」整行，保留大号当前温度、天气图标/文字、穿衣建议和四项指标
- 高度：expandedHeight 134→126，展开窗口 460×224、可见高度 163.5pt；日历收紧标题/星期/行间距，天气靠删除整行腾出空间，任务面板三行仍完整
- 进度：HarnessTask.progress 只在 total>0 时返回 completed/total（0/6 也如实为 0）；TaskBarLayerView / CollapsedTaskBarView 删除左右扫动画，没有 todo 或总数未知时只画空轨，不再用 32% 假进度
- 验证：/tmp/new_calendar.png、/tmp/new_weather.png、/tmp/new_tasks.png、/tmp/new_collapsed.png；节气/节日单元测试覆盖 2026-01-01、02-16/17、04-05、06-05、12-07/22
- 版本 0.5.22 / build 37

## 0.5.23 进度条可见性与网易云重连（2026-12-01 深夜）
- 用户 m10886：任务进度条还是没显示；网易云播放偶现 bug；发布并确保市场可搜到
- 进度：HarnessTask 增加 inProgress，progress 改为（completed + inProgress × 0.5）/ total；进行中的一项按半项计入，0/6 不再是一条完全空的轨；仍不做左右扫动画，没有 todo 才留空轨
- 网易云：CDPClient.open 改为在串行队列里先关旧连接再建新连接，旧连接回调按 conn 身份丢弃，点击回调也按 connectionID 丢弃旧代结果；NeteaseBridge 连接期保持 connecting=true + 4s 超时，断开后保留曲目 5s，连续两帧空标题不立刻清空，播放控制断开时暂存并在重连后补发，DOM 未就绪时半秒重试一次
- 验证：构建通过并安装；用 HarnessService 独立探针读取真实缓存，输出 running=true 0/6 inProgress=1 progress=0.0833，确认扫描与权重计算正确；屏幕锁定，未做视觉确认
- 版本 0.5.23 / build 38

## 0.5.24 歌词点击跳转（2026-12-01 深夜）
- 用户 m11816：「点击歌词可以挑转时间」；点某一句歌词跳到该句的时间点
- LyricsPanelView 每行 Text 加 contentShape(Rectangle()) + onTapGesture，回调 onSeek(line.time)；当前行白色、其余 0.3 白，点击不影响滚动吸附
- ExpandedIslandView 传闭包：duration > 0 才跳，时间夹在 0...duration；MediaController.seek 同步更新 elapsed/baseElapsed/baseStamp 后再发给网易云或 MediaRemote
- 验证：把 LyricsPanelView 单独放进 NSHostingView，注入 mouseDown/mouseUp，onSeek 成功收到 12.0（PASS hit=12.0）；完整构建 exit 0。屏幕在深夜仍锁定，未能在真实岛上做点按和截图，需解锁后目视确认一次
- 版本 0.5.24 / build 39

## 0.5.25 歌词点击改为 Button（2026-12-02 凌晨）
- 0.5.24 的 Text + onTapGesture 在真实窗口里没有触发：解锁后用 /tmp/click 点在歌词行上，日志没有 lyric seek，播放时间继续走；此前的 NSHostingView 隔离测试 PASS 不能代表真实面板
- LyricsPanelView 每行改为 plain Button，action 直接调用 onSeek(line.time)；外观、字号、当前行高亮、滚动吸附都不变
- 实测：点「I can see the fire…」后 /tmp/island_ui.log 输出 lyric seek seconds=99 duration=168，播放时间从 1:34 跳到 1:40，截图 /tmp/lyricbtn_after.png
- 版本 0.5.25 / build 40

## 0.5.26 空进度轨可见性（2026-12-02 凌晨）
- 用户反馈看不到进度条：没有 todo 时只剩空轨，但 3pt / 10% 白在黑色岛上几乎不可见
- TaskBarLayerView 与 CollapsedTaskBarView 的轨道从 3pt / 0.10 白提到 4pt / 0.22 白，圆角 2；填充逻辑不变，没有 todo 时仍是空轨，不伪造进度
- 验证：/tmp/tasks_0526.png，展开任务面板里 dsh-Mac-island 行下的空轨清晰可见
- 版本 0.5.26 / build 41

## 0.5.27 收起态空轨进入岛体（2026-12-02 凌晨）
- 0.5.26 只改了轨道亮度；收起态仍然看不到：taskBar 贴 y=0 时落在岛体下缘之外，整条被裁掉
- 把收起态 taskBar 从 y=0 上移到 y=4，高度同步为 4；空轨和蓝条都进入黑色岛体，不再贴窗口下边界
- 验证：/tmp/track_y4.png，收起态任务行下方出现清晰空轨；展开态任务面板仍用 4pt / 0.22 白
- 版本 0.5.27 / build 42

## 0.5.28 运行中空轨改为蓝线（2026-12-02 早）
- 用户反馈「任务进度条不亮」：没有 todo 时 progress 为 nil，只有灰轨，没有蓝色填充
- 运行中且 progress 为 nil 时，空轨改为低饱和蓝（alpha 0.34）+ 蓝色柔光；progress 有值时仍用白轨 + 蓝色填充，不伪造百分比
- 版本 0.5.28 / build 43

## 0.5.29 运行中起点渐变光点（2026-12-02 早）
- 用户要求「加上渐变光点」：运行中且没有可见 todo 进度时，在轨道起点画 18pt 蓝色→白色渐变光点，末端一颗白色 glow；不伪造百分比
- TaskBarLayerView 与 CollapsedTaskBarView 都加；progress 有值时仍走原填充+末端光点
- 版本 0.5.29 / build 44

## 0.5.30 进度光点跑起来 + 外部媒体显示应用（2026-12-02 中午）
- 用户 m13650：「任务进度条没有随进度移动啊」；0.5.29 的 18pt 光点固定在起点
- TaskBarLayerView / CollapsedTaskBarView 在 progress 为 nil 时用 CAKeyframeAnimation 让光点沿整条轨道来回移动（1.7s ease-in-out，autoreverse）；有真实 todo 进度时仍按比例填充，只重建动画，不伪造百分比
- 用户 m13658：「灵动岛的媒体显示直接显示正在播放媒体的应用」；ExpandedIslandView 外部源主标题改为 appName（B站/Chrome/QuickTime 等），内容标题退到第二行；网易云保持歌名+歌手
- 实测 QuickTime 播放外部音频：展开岛显示 QuickTime Player / island_test.aiff 和 QuickTime 图标；收起态任务条光点在轨道上来回移动
- 版本 0.5.30 / build 45；B站专属控制（暂停/进度/跳转）按 m13757 暂不做

## 0.5.31 无 todo 时按 turn 时间缓慢推进（2026-12-02 中午）
- 用户 m14010 问任务条能不能随进度缓慢推进；此前没有 todo 时 progress 为 nil，只剩光点来回
- HarnessTask 增加 turnStartedAt（sessionListMetadata.lastPromptAt，即当前 turn 起点）；没有 todo 时 progress = 0.9 * (1 - exp(-elapsed/600))，2% 起步、封顶 90%，有 todo 仍用真实完成比例
- HarnessService 扫描间隔 4s→1s，任务条和任务面板每秒平滑更新；新 turn 会重新从 2% 开始
- 版本 0.5.31 / build 46

## 0.5.32 去掉有颜色的空轨（2026-12-02 中午）
- 用户 m14126：「不要有颜色的空轨，只显示进度条」
- TaskBarLayerView / CollapsedTaskBarView 的轨道改为透明、去阴影：没有走到的部分就是黑色岛体，只保留已经走到的进度条；有 todo 时仍按 completed/total 填充，无 todo 时按 turn 时间估算
- 版本 0.5.32 / build 47

## 0.5.33 控制 B站桌面端：暂停、进度与跳转（2026-12-02 下午）
- 用户 m14388 明确「B站播放我指的是B站软件」，需要暂停/播放、进度显示和可跳转时间
- AudioActivity：CoreAudio 探测到的 `com.bilibili.bilibiliPC.helper` 归一到宿主 `com.bilibili.bilibiliPC`，否则岛只认成匿名外部声音；启动时已在播放的源也调用 promoteBaseline，修掉启动后不显示的问题
- 新增 Media/BiliRemote.swift：按 bundle id 找 B站播放器窗口，从「播放/暂停」按钮所在行的两个时间文本读当前/总时长；暂停用 AXPress，不需要前台；跳转没有 AX 控件，先把 B站 激活并确认 isActive，再在控制层顶部按比例点一下，随后把前台还给原应用；激活失败直接放弃，绝不向错误窗口发点击
- MediaController：B站 走 BiliRemote 取 duration/elapsed，1s 轮询；暂停后 CoreAudio 没声音时用 biliHold 兜底留在岛上；togglePlayPause/seek 优先走 BiliRemote
- ExpandedIslandView：外部源只要有 duration 就显示进度条和播放/暂停按钮，右侧提示「拖动进度条跳转」
- 首次使用需给灵动岛「辅助功能」权限；拒绝后不重试
- 实测：B站 播放 20:18 视频，岛上显示 6:55/20:18；点暂停后 B站 时间停住，再点恢复；拖进度条到 75% 后 B站 跳到 15:28 并继续播放；收起态图标/波形正常
- 版本 0.5.33 / build 48

## 0.5.34 Apple Music / Spotify 完整曲目与控制（2026-12-02 下午）
- 用户 m15518：「做一下applemusic和spotify」
- 新增 Media/ScriptedMusicRemote.swift：串行队列跑 AppleScript，读取 player state、name/artist/album/duration/player position；Spotify 额外读 artwork url 并把毫秒换成秒；toggle/next/previous/seek 都走脚本
- MediaController：1.2s 轮询两个应用，播放中的源优先；同一个源暂停时继续用脚本曲目压住 AudioActivity 的「正在播放声音」占位，别的应用真的在出声时不抢；封面走 iTunes Search API（Apple Music）或 Spotify artwork url
- BiliRemote：查询窗口前设置 AXEnhancedUserInterface / AXManualAccessibility，Chromium 收到请求后才会构建 B站 的 web 辅助功能树；否则新启动的 B站 读不到播放按钮（这两个 setter 即使返回 -25208 / -25205 也会触发）
- 实测：Apple Music 播放本地曲目时显示歌名/进度并暂停、恢复、拖到 50% 跳转；B站 全新启动后岛自动读到 10:07 总时长，暂停/继续和 25% 跳转正常
- 版本 0.5.34 / build 49

## 0.5.35 修复播放源里重复的 B站图标（2026-12-02 下午）
- 现象：播放源展开后会出现两个一模一样的 B站 图标
- 根因：旧版本的 AudioActivity 曾把音频 Helper 的 `com.bilibili.bilibiliPC.helper` 持久化进 `island.recentSources`；之后归一成宿主 `com.bilibili.bilibiliPC`，图标查询也把 Helper 归一到宿主，但 recent 的去重仍按原始 bundle id，宿主和 Helper 就成了两个不同的源
- 修复：加载 recent 时归一成宿主并去重，回写清理旧数据；recordRecent 写入前归一；MediaController.rebuildSources 再按宿主 id 去一次重，播放源最多四个的限制不变
- 实测：清理前列表为「B站、网易云、Music、B站（Helper）」四项；启动 0.5.35 后 `island.recentSources` 只剩「B站、Music」两项，播放源展开只有一个 B站 图标
- 版本 0.5.35 / build 50

## 0.5.36 B站 进度条改为只读（2026-12-02 下午）
- 用户要求「B站的进度条不要拖动算了」
- ProgressBarNSView 增加 interactive 开关：关闭时不画 pointingHand 光标、mouseDown 直接返回，不会预览或 onCommit
- ExpandedIslandView 对 B站（currentSourceID == BiliRemote.bundleID）传 interactive: false；右侧提示从「拖动进度条跳转」改成「进度仅供查看」
- 保留暂停/播放和当前/总时长；B站 内跳转仍由用户自己在 B站 里拖
- README、市场简介、B站 截图同步改为只读进度
- 实测：B站 13:20 视频，岛上点进度条后时间从 0:24 正常走到 0:27，没有跳到 6:40，B站 也没有被切到前台
- 版本 0.5.36 / build 51

## 0.5.37 精简媒体控制代码（2026-12-02 下午）
- 用户 m16459：「精简一下代码，不要影响任何正常功能」
- BiliRemote 删除 0.5.36 已无入口的 seek 路径：seek(to:)、Target.overlay、frame(of:)、isRunning、CoreGraphics 导入；文件从约 245 行降到 185 行，播放/暂停、读时间、定位窗口不变
- MediaController.seek(to:) 删除 B站 分支，只保留 Apple Music/Spotify 脚本源；B站 进度条本来就是只读
- ScriptedMusicRemote 删除未使用的 displayName
- 静态 diff 确认只删死代码；debug 构建通过，B站 岛上仍显示「哔哩哔哩 / 进度仅供查看」，Apple Music 控制路径未改
- 版本 0.5.37 / build 52

## 0.5.38 节假日、日历内新建日程与进度条起点（2026-12-02 晚）
- 用户 m17601：「日历把节假日也加进去，点击右边空白区域可以在当日增添日程（在日历上用其他的颜色表示）把节气的时间的日历颜色删掉统一。进度条在刚开始的时候看不到，因为圆角和他有遮挡关系，你解决一下」
- ChineseCalendarMarks 重写：内置 2026 / 2027 国务院放假区间（元旦、春节、清明、劳动、端午、中秋、国庆），整段假期在月历上标橙，右栏摘要显示「元旦 1/1–3」；保留农历节日与 24 节气；节气不再着色，清明只在假期里显示一次
- MonthCalendarView：删除蓝色节气 tint，只保留节假日橙色；有非全天日程的日期在数字下加 3.5pt 绿色圆点
- AgendaView：月摘要改为整段假期；标题栏加 +；非编辑态点右栏空白处进入「新建日程」；编辑态内联标题、开始/结束时间、取消/添加，保存到系统默认日历
- CalendarService：新增 eventDays、isComposing/draftTitle/draftStart/draftError、beginCompose/cancelCompose/addDraft、reloadMonthAgenda；切日期/月份自动取消编辑
- IslandPanel.canBecomeKey 改为仅新建日程时为 true；IslandWindowController 新增 focusComposer/endComposerFocus，新建时临时把激活策略切到 regular 并激活 app，结束后恢复前台应用和策略，保证输入框能接收键盘
- ProgressBarView：填充宽度最小 2pt，圆角改为 min(1.5, 宽度/2)，刚开始播放时不会再被圆角吃掉
- 实测：日历授权后点右栏空白处打开「新建日程 · 1月1日」；输入标题、09:00–10:00，添加成功，事件出现在右栏；删除后岛刷新消失；1/2、1/3 橙色，1/15 腊八橙色，节气无色；选中 1/2 后 1/1 下出现绿点；Apple Music 从 0.56s 播放时进度条起点可见
- 新建日程时切换日期/月份会先结束输入并交还焦点，再刷新右栏
- 版本 0.5.38 / build 53

## 0.5.39 日历内联新建、绿点下移与天气只按定位（2026-12-02 晚）
- 用户 m18321：「那个增加日程的点击区域做大一点，覆盖“今日日程”以下的所有区域，删掉当月节气/假期在右边板块的显示，只在左侧显示。没有日程时显示（今日没有更多安排，点击以添加），点击后不用显示输入框，直接在板块内添加文字就可以了，添加文字后再选择时间，起止时间都可以选择修改，不要白色输入框太难看了模仿苹果官方ui。如果当日有日程，其显示的点往下移动一点不要和数字挨太近了。天气右边板块的下面两行信息向上平移一些。天气的设定只按当前地理位置的来。」
- AgendaView 重写：「今日日程」以下整块都是新建入口，非编辑态内容不再拦截点击；空状态文案固定为「今日没有更多安排，点击以添加」（非今天为「这天没有安排，点击以添加」）。右栏删掉当月节气/假期摘要和日期标题里的节日后缀，节假日只在左侧月历显示。
- 新建日程改成内联编辑：标题用无边框 plain TextField + 自绘 placeholder，不出现白色输入框；输入标题后才出现起止时间；时间用深色 popover 里的时/分 Menu 选择，起止都能改，分钟按 5 分钟一格；结束时间早于开始时间会显示提示，checkmark 同时禁用。
- CalendarService：draftEnd、draftTimeField（.start/.end）、canAddDraft、addDraft 的结束时间 guard；beginCompose 默认开始时间的下一个整点、结束 +1 小时；切日期/月份取消编辑。
- IslandWindowController：focusComposer 后延迟 80ms 找到第一个可编辑 NSTextField 并 makeFirstResponder，点空白后可直接打字。
- MonthCalendarView：日程绿点从数字旁边移到数字下方独立一行 3pt，日期格高度 17；节气不再着色，只保留节假日橙色。
- WeatherPanelView：右栏「今天宜穿…」和体感/湿度/风速/降水两行整体上移 20pt，不再贴底。
- WeatherService：删除系统「天气」App 的 AX 兜底和 refreshFromWeatherApp；Open-Meteo 失败直接显示错误，天气只按 CoreLocation 当前位置，避免系统天气里手动设置的其他城市串进来；README 同步删除回退说明。
- 实测：点右栏 y=110/140 都能打开 composer；标题可直接键入；选小时 20→09 后时间行变 09:00；checkmark 添加成功、日期下出现绿点；popover 深色无白框；天气江夏区 17°C，右栏两行已上移；测试事件已清理，真实「沙丘3」保留。
- 版本 0.5.39 / build 54

## 0.5.40 日程悬停删除、内联时间滚轮与天气继续上移（2026-12-02 晚）
- 用户 m19125：「再往上移动。现在鼠标悬浮在已有日程时在最右侧显示删除插件支持一件删掉。选择时间时的勾图标与上方图标对齐；选择时间时做指针上下划选择切那个板块高低不超过岛的下界。」
- AgendaView：已有日程行悬停时行尾出现垃圾桶，点一次直接删除；标题行 xmark 与时间行 checkmark 都固定 14×14，右边缘对齐；起止时间改为右栏内联三行滚轮（小时/分钟），滚轮或上下拖动改值，面板高 54pt，底边留在岛内。
- CalendarService：新增 hoveredAgendaID / agendaError、delete(_:)（EventKit remove 后 reload）、setHoveredAgenda；切日期/月份/新建时清空悬停与错误。
- WeatherPanelView：右栏温度与「今天宜穿」之间的空隙从 20pt 收到 2pt，体感/湿度/风速/降水两行继续上移。
- 实测：悬停出现垃圾桶，点 (1052,68) 删除测试事件；标题内联输入「设计评审」，时间滚轮显示 19/20/21 与 59/00/01，底部约 y=139.5，岛下界 y=156；滚轮 -30 把 20:00 改成 19:00，拖动分钟 00→58；天气右栏两行 AX y=96/116。
- 版本 0.5.40 / build 55

## 0.5.41 收起态任务条起步与完成动画（2026-12-02 晚）
- 用户 m19421：「任务进度条如果是收起态就先多显示一点再缓慢增加。当你的输出快结束但进度条还没走完时就让他加速走完然后接任务成功的动画」
- CollapsedTaskBarView：新增 normalColor / successColor；update 支持自定义动画时长；进度到 100% 时填充、末端高光和阴影一起切成成功绿
- IslandWindowController：每个任务第一次出现时记录 taskBarStartedAt，收起态显示 `headStart = 0.22 + 0.13 * (1 - exp(-elapsed / 55))` 加 `creep = 0.22 * (1 - exp(-elapsed / 260))`，封顶 0.92，并取实际进度与估算值的较大者；任务完成时先进入 finishing 状态，用 0.55 秒把底条补到 100% 并变绿，0.72 秒后再弹「任务完成」提示
- 完成动画期间用 activeSnapshot 把任务复制成 running 状态显示，避免绿色条旁边突然出现「空闲」
- IslandRootView：完成提示改为 scale + opacity 的插入过渡，配 spring 动画
- HarnessService：仅在 DEBUG 下支持 ISLAND_HARNESS_DIR，隔离测试假任务
- 实测（debug 假任务）：启动 2 秒底条约 22%，21 秒后仍缓慢增长；把任务翻成 idle 后底条先补满变绿并保留「第 7 步」，约 0.7 秒后弹出「Island Finish Test / 任务完成」提示；独立提示实例 AX 正常
- 版本 0.5.41 / build 56

## 0.5.42 ChatGPT 桌面端任务状态与 Apple Music 原生封面（2026-12-02 晚）
- 用户 m19772：「对于ai工作状态，是陪一下chatgpt」；同时并行会话在修 Apple Music 封面抓取。
- 新增 Harness/ChatGPTActivity.swift：读 ~/.codex/logs_2.sqlite 的 codex_app_server::outgoing_message 事件，比较 turn/started 与 turn/completed 的 id；start 行被日志轮转掉时保留 lastStartID 继续显示；start 超过 1 小时视为完成；标题取 ~/.codex/sqlite/codex.db 的 local_thread_catalog 最新 display_title，失败退 "ChatGPT"。
- HarnessService：新增 HarnessTaskSource（dsh / chatgpt）；ChatGPT 任务 id 为 "__chatgpt__"，detail 显示「正在生成 / 空闲」；完成后保留一轮 idle 快照触发完成回调；读日志失败时保留上一帧，不误报完成；ChatGPT 完成最短 3 秒、提示冷却 3 秒（DSH 仍为 20 / 30 秒）。
- IslandWindowController：完成时即使任务条已被 UI 收起，也补 0.55 秒绿色满条，0.72 秒后再弹完成提示；activeSnapshot 复制 source，绿色条旁不再显示「空闲」。
- Apple Music：ScriptedMusicRemote.artwork 用 AppleScript 读 Music.app 当前曲目的 raw data of artwork，缩到 600px；MediaController 新曲目清空 artworkKey；读不到才退回 iTunes Search，并把 limit 提到 5、按歌名（歌手辅助）匹配，避免同名 / 翻唱配错图。旧的 B站暂停占位与脚本源暂停保留逻辑删除，暂停后不再留岛。
- 防误报：ChatGPTActivity 先确认 ChatGPT 进程存在，并在 PID 变化（重启）或 start 早于本次启动时清掉旧状态；Codex 把 logs 表整体清空时直接判空闲，不再拿旧 start id 挂一小时。
- 实测：ChatGPT 600 词 essay 运行时收起态显示「ChatGPT · 标题 / 正在生成」和蓝色进度条；完成时底条补满变成功绿，随后显示「✓ ChatGPT · 标题 / 任务完成」；日志 finish branch can=true。Codex 日志轮转导致 20:50 提前完成的问题已用 keepRunning 修复。
- 版本 0.5.42 / build 57

## 0.5.43 导航设置、AI 任务面板与 ChatGPT 状态修复（2026-12-02 晚）
- 用户 m20522：「ai板块现在加收起和上划查看，在软件名最右侧加一个收起按键可以收起其会话，下滑列表可以显示其他ai软件，如果多任务运行时有任务跑完了就在收起态时直接显示进度条跑完的动画然后任务完成的提示，点击对应的会话可以到对应的软件中。然后加一个设置按钮：现在除了设置只在右边留1个导航键，一个导航栏包括设置键只能一行同时存在5个，点击设置可以设置导航栏的顺序、增减按钮（功能）。在这个功能下增加：是否开机自启的勾选选项。然后解决一下切换桌面时他会闪一下」；m20558：「chatgpt的任务完成响应再快一点」。
- 新增 Island/NavigationSettings.swift：IslandNavItem（媒体 / 日历 / 天气 / 隔空投送 / AI 任务 / 设置），NavigationSettings.shared 持久化到 UserDefaults 的 island.navigation.items；最多 5 项，设置固定最后且不可移除；左耳放前 3 个非设置项，右耳放其余项 + 设置；提供 add / remove / moveUp / moveDown；开机自启用 SMAppService.mainApp 注册 / 注销，失败写 errorMessage。
- 新增 Island/SettingsView.swift：黑色 360×430 设置窗，导航项上移 / 下移 / 移除，未启用功能用 plus 添加，开机自启 Toggle；自绘 xmark 关闭，隐藏系统红绿灯；SettingsWindowController.shared 用 floating NSPanel 承载。
- IslandNavBar 改为按 NavigationSettings 渲染左右耳朵；齿轮项打开设置，隔空投送仍走原动作；ExpandedIslandView / IslandRootView 透传 onSettings，IslandWindowController 接 SettingsWindowController.shared.show()。
- TaskBoardView 重做：AIBoardState.shared 管理整体收起与各软件会话收起；按 DSH / ChatGPT 分组，组头显示运行数并可单独收起；列表用 ScrollView，可下滑看另一个软件；整体收起后只显示运行摘要一行，组头与摘要都支持上划展开；行点击统一 HarnessLink.open(task:)，ChatGPT 行标题去掉「ChatGPT · 」前缀。
- HarnessLink 增加 open(task:)、open(title:lastActive:source:)、focusChatGPT()；ChatGPT 会话激活 com.openai.codex，找不到时用 NSWorkspace 打开；DSH 仍走 openSession。
- 完成动画支持多任务：handleTaskFinished 不再要求没有别的 running，任何任务结束都先播补满绿条，结束后把剩余 running 任务接回再弹提示；applyTaskActivity 在 finishing 期间保留收尾任务，不被其他 running 覆盖；completeTaskBarAnimation 先隐藏旧任务条并延迟 0.20 秒再插提示，避免两行文字叠一帧。
- ChatGPT 检测修复：NSRunningApplication 查询不能放在 HarnessScanner 的后台队列（会查不到 app 而误判 idle）；改为 HarnessService.refresh 在主线程取 ChatGPT.app 的 running / launchDate，作为 ChatGPTAppInfo 传给后台 scan；ChatGPTActivity.probe 仍可在独立测试时自行查 AppKit。
- ChatGPT 完成提速：HarnessService 的最短运行时间与提示冷却从 3/3 秒降到 1/1 秒；finishTiming 对 ChatGPT 用 0.42 秒补条、0.50 秒后提示（DSH 仍 0.55 / 0.72 秒）。
- 切桌面残影：IslandPanel 保持 NSPanel + statusWindow+1 + canJoinAllSpaces / fullScreenAuxiliary / stationary / ignoresCycle；activeSpaceDidChange 时强制 alpha=1、重设 collectionBehavior、setFrame 和 orderFrontRegardless；ScreenGeometry 的 frame 取整。录屏里黑帧从 12 帧降到约 9 帧（约 0.2 秒），仍会被 WindowServer 搬动，未彻底解决。
- 实测：设置里移除媒体、加回隔空投送后导航立即更新并持久化；齿轮能打开设置；开机自启 Toggle 可开可关；AI 面板收起后显示运行摘要 + DeepSeek Harness / ChatGPT 两行，单独收起 DSH 组后只剩组头；多任务 /tmp/multi_finish3.mov 中绿条补满后接「Multi A / 任务完成」，提示消失后 Multi B 接回，无叠影；ChatGPT 测试在 island_ui.log 出现 task bar active=true 和 finish branch can=true，运行条与绿条均可显示。
- 已知：切 Space 仍有约 0.2 秒空档；这是 WindowServer 的窗口搬运，公开 API 下未找到彻底阻止的方法。
- 版本 0.5.43 / build 58
## 0.5.44 无播放时的播放源列表（2026-12-02 晚）
- 用户 m21613：「没有播放时除了刷新按钮还需要之前做的媒体选择列表」。
- ExpandedIslandView：无音源时右栏不再显示「暂未获取歌词」，改为 sourceListColumn：标题「播放源」+ 最近 3 个 PlaybackSource 行（22pt 圆形应用图标 + 名称）；点击沿用 media.selectSource，外部应用会被带到前台并显示 6 秒占位，出声后自动切到正常媒体布局；没有最近源时显示「暂无可选播放器」。左栏保持「暂未播放」「接管/打开网易云」「刷新」。
- 实测：debug 空态右栏显示哔哩哔哩 / Chrome / 音乐三行；点哔哩哔哩后应用被激活并开始播放 Real Me，岛切换到正常媒体布局；暂停后回到空态和播放源列表。
- 版本 0.5.44 / build 59

## 0.5.45 岛内设置与 AI 面板精简（2026-12-02 晚）
- 用户 m21434：设置界面在岛内完成；导航按钮排成一行，可拖动排序，也可把未选按钮拖到已选上替换；AI 面板只显示有的 AI 软件，不折叠软件、只折叠各自软件的会话，并删掉软件下面的小字。
- SettingsView 重写为岛内设置页，不再创建独立 NSPanel/SettingsWindowController；ExpandedIslandView 增加 .settings 分区，IslandViewModel.contentHeight 在 166pt 与普通 126pt 间切换，窗口 targetFrame / screenChanged 跟随；齿轮打开时 section = .settings，收起时自动回到媒体；关闭 x 回到媒体。
- 设置页导航行：已选功能 + 未选功能 + 设置键排成一行（媒体/日历/天气/投送/任务/设置），实心为已选、虚线为未选；NavigationSettings.drop(dragged, onto:) 支持已选排序、未选插入/满 5 个时替换目标、已选拖到未选移除；拖放由 NavPillDropDelegate 处理，开机自启改为自绘胶囊开关。
- AI 面板：sources 只保留本机安装且当前有会话的 .dsh/.chatgpt，空分组不出现；组头删除「运行中/空闲/无任务」小字和空态提示，只留软件名 + 会话收起箭头；收起摘要不再列每个软件的状态行；仍保留整个 AI 面板收起与上划展开。
- 实测：ISLAND_SETTINGS_TEST 打开岛内设置，截图 /tmp/settings_inline2.png；把投送拖到媒体上替换成功（/tmp/settings_drag1.png），再把任务拖到虚线媒体区移除成功（/tmp/settings_drag2.png）；x 关闭回到媒体、齿轮可重新打开（/tmp/settings_closed.png、/tmp/settings_reopened.png）；自绘开机自启开关开启为蓝色（/tmp/settings_toggle_on.png）；AI 面板 /tmp/ai_after2.png 只显示 DSH 组，组头无状态小字。
- 版本 0.5.45 / build 60

## 0.5.46 网易云空态自动接管（2026-12-02 晚）
- 用户：「接管网易云」这个不要写出来，你自己刷新接管。
- ExpandedIslandView 空态删除「接管网易云 / 正在接管…」按钮；保留「打开网易云」（仅 app 未运行时）和「刷新」。
- NeteaseBridge 增加 autoTakeOverIfNeeded(after:)：空态出现、appRunning 变为 true、或点刷新时，先给正常 9222 连接 2 秒（刷新为 1 秒），仍连不上且 app 在跑才自动调用 takeOver()；连接成功时取消待执行任务。
- 实测：空态截图 /tmp/empty_no_takeover.png 只剩「刷新」；点刷新后 /tmp/empty_refresh_after.png 状态正常、无崩溃。
- 版本 0.5.46 / build 61

## 0.5.47 暂停时不显示播放源列表（2026-12-02 晚）
- 用户：只是暂停不要显示；播放源列表只在没有可用的媒体源时才显示；点击图标打开对应软件。
- MediaController 增加 @Published hasPausedSource：网易云 / Apple Music / Spotify 任意一个载着曲目但暂停时为 true；recompute 时更新，acceptScripted 暂停后也重算，避免关掉播放器后标记不回落。
- ExpandedIslandView 右栏在 hasPausedSource 时显示「播放已暂停」，不再顶出 sourceListColumn；sourceListColumn 只在完全没有媒体源时出现。
- selectSource 改为先 activateSourceApp：运行中应用 activate，未运行按 bundleID 打开应用；当前源也执行，保证点图标就是打开软件，而不只是切显示。
- 验证：暂停测试受 Music 库无曲目限制，未能构造真实暂停截图；空态 /tmp/empty_no_takeover.png 仍显示播放源列表（符合“没有媒体源才显示”）；编译通过。
- 版本 0.5.47 / build 62

## 0.5.48 暂停保留最后一帧（2026-12-03 早）
- 用户 m21857：暂停后歌曲信息不应该消失；应读取正在运行的媒体播放器，有就显示之前的暂停态，一个都检测不到再回到空态；以后 GitHub 上线需先允许。
- MediaController 不再在无声音时直接 clear：applyPriority 先走 applyPausedFallback，当前源 / 网易云 / 脚本源只要对应播放器仍在运行就保留暂停快照；keepPausedSnapshot 复制 nowPlaying、rate=0，B站顺便补时长。
- 新增 mediaPlayerBundles 白名单与 isRunningMediaPlayer（只认专用音乐/视频客户端，不认浏览器）；acceptScripted 无播放时用 pausedScriptedTrack 保留暂停曲目；clearNowPlaying 只在所有白名单播放器退出后执行。
- 实测：网易云 Real Me 暂停后岛仍显示封面 / 歌名 / 歌手 / 2:42 进度和播放按钮；退出网易云后回到「暂未播放」+ 播放源列表。截图 /tmp/paused_stable.png、/tmp/empty_after_pause_fix.png。
- 版本 0.5.48 / build 63

## 0.5.49 空态播放源列表补上已打开的播放器（2026-12-03 早）
- 用户 m22156：打开 B站后媒体源列表没有 B站。
- 两个原因：0.5.47 的 `hasPausedSource` 在无曲目时把右栏换成「播放已暂停」，把播放源列表挡住了；`rebuildSources` 只收「正在播放 / 最近出声」的应用，B站开着但还没播放时不在 `recent` 里。
- ExpandedIslandView 右栏在 `track.hasTrack == false` 时直接显示 `sourceListColumn`；删除不再需要的 `pausedColumn` 和 `MediaController.hasPausedSource`。
- MediaController 新增按固定顺序的 `mediaPlayerOrder`（B站排第一）并由它构造白名单；`rebuildSources` 在「当前出声的源」之后追加所有正在运行的专用播放器，再补最近播放源，按最多 4 个截断。
- 验证：debug 空态截图 /tmp/bili_source_list2.png 右栏显示「哔哩哔哩 / 音乐 / Chrome」，B站排第一；点击走 activateSourceApp 打开对应应用。
- 版本 0.5.49 / build 64

## 0.5.50 设置页拖动实时让位与竖线分隔（2026-12-03 早）
- 用户：设置页拖动动画丝滑一点，一旦拖动就自动补齐；未装配和已装配导航中间加竖线；删掉灵动岛设置右侧的叉键。
- SettingsView 用 `SettingsDragState`（ObservableObject）保存 dragging / liveDropApplied；本机只有 CLT，没有 SwiftUI 宏，`@State` / `@Binding` 编译不过，所以状态放在单例对象里。
- DropDelegate.dropEntered 时用 spring 动画直接调用 NavigationSettings.drop 做实时预览，行内其余按钮立刻让位；drop 完成后重置状态；HStack 同时按 items 变化加 spring 动画。
- 已选按钮和虚线未选按钮之间加 1pt 竖线（没有未选项时不显示）；标题栏删除 xmark 和 onClose。
- 验证：慢速拖动「投送」到「媒体」，导航实时变成 投送 / 媒体 / 日历 / 天气（自动补齐到 4 个）；把「天气」拖到未选「投送」会移除天气；截图 /tmp/settings_after_drag2.png、/tmp/settings_reset_crop.png。
- 版本 0.5.50 / build 65

## 0.5.51 五项改造：播放源、导航分组、提醒、AI 面板、充电动画（2026-12-03 中午）
- 用户 m22424 要求这一轮全部做完：运行中的网易云要出现在播放源；暂未播放右栏改成可上下滑动列表；设置页改上下两行、已装载分左右两组、拖未装载上去原位替换、左右互不影响、Apple 式跟手动画；提醒接进日程列表；AI 面板去掉标题并按实际安装软件分组；充电时左耳电池、右耳环、展开环形电量。
- 媒体：`MediaController.mediaPlayerOrder` 把 `com.netease.163music` 放在 B站之后、Apple Music 之前，`isRunningMediaPlayer("netease")` 才能命中原先缺失的白名单；`rebuildSources` 在「网易云有声」之后补一段「网易云进程在、暂停或没选歌也加入」，再接当前出声源、运行中的专用播放器、最近源，删掉原来的 `prefix(4)`，不再截断。`ExpandedIslandView.sourceListColumn` 改成纵向 `ScrollView`，删掉 `prefix(3)`，列表可上下滚动。`activateSourceApp` 改为优先 `NSWorkspace.urlForApplication` + `OpenConfiguration.activates = true` + `openApplication`，找不到 URL 才回退 `activate`，点播放源能真正把 app 带到前台。
- 验证：运行网易云但不播放时，空态右栏显示「网易云音乐 / 哔哩哔哩 / 音乐」，网易云第一，截图 /tmp/media_netease_fixed.png；点网易云一行后 frontmost 变为 NeteaseMusic。当前只有 3 个源，滚动本身未触发，代码已去掉条数上限。
- 设置：`NavigationSettings` 重写为显式 `leftFeatures` / `rightFeatures`，容量左 3 右 1，`items = left + right + settings`；新增 `IslandNavGroup`、`group(of:)`、`add(_:to:)`、`drop(_:onto:)`。同组拖动只重排本组；未装载项拖到已装载组满时原位替换；跨组拖动忽略，保证左组与右组互不影响。`SettingsView` 上行「已装载」按左耳 / 右耳分组，中间 1pt 竖线，设置固定最右；下行「未装载」横向滚动；保留 `SettingsDragState` / `NavPillDropDelegate` 的实时让位，新增空组 `NavGroupDropDelegate`；`settingsHeight` 166 → 220，开机自启开关完整可见。
- 验证：把「投送」拖到左组「媒体」上，defaults 变为 left=[airdrop, calendar, weather]、right=[tasks]，左组原位替换、右组不变，截图 /tmp/settings_left_drag.png；此前也验证过拖到右组「任务」只改右组。测试后恢复 left=[media, calendar, weather]、right=[tasks]，并关闭开机自启（/tmp/settings_login_off.png）。注意 `~/Library/LaunchAgents/local.dsh.dynamicisland.plist` 是 scripts/install.sh --login 创建的 legacy 自启，不受设置开关控制。
- 提醒：`CalendarService` 的 `AgendaItem` 增加 `AgendaKind(.event/.reminder)`、`hasTime`、`reminderStatus`；新增 `eventItems` / `reminderItems`、`publishAgenda`、`loadEventItems`、`reloadReminders`、`agendaItem(from:day:showingToday:)`。`EKReminder` 只收 `dueDateComponents` 落在当天、未完成的提醒；今天有时间的提醒到点后才显示；无时间 / 无日期的提醒显示内容但不显示时间；删除按 kind 分别删 `EKEvent` / `EKReminder`；监听 `.EKEventStoreChanged` 立即重载；`request()` 同时请求日历和提醒权限。`AgendaView` 增加时间标签、铃铛图标、删除提示，并接入滚动列表。
- 验证：Info.plist 补 `NSRemindersFullAccessUsageDescription` / `NSRemindersUsageDescription` 后授权弹窗出现，TCC reminderAuth=3；岛内显示「岛测试-定时已到 12:03」和 UBC面试准备 / 灵动岛更新 / 裁剪中心文件 / 网站更新 / 博客切片（无时间），未来时间的「岛测试-定时未来」被隐藏；日历面板 196 高、列表 maxHeight 120 时 6 条全部可见，截图 /tmp/reminders_finalheight.png。岛内垃圾桶删「博客切片」后系统 Reminders 同步消失；系统删「岛测试-无时间」后岛内立即消失（/tmp/reminder_system_delete.png）。测试误删的用户提醒「博客切片」已重建，测试提醒已清理。
- AI 面板：`TaskBoardView` 新增 `AIBoardApp` / `AIAppCatalog`，按 `~/.dsh` 收 DSH、按 `com.openai.codex` 收 ChatGPT，再扫 /Applications 名称里的 chatgpt / claude / perplexity / gemini / copilot / cursor / deepseek；没有会话的软件保留分组并显示「暂无会话」。header 删除「AI 任务」文字和 sparkles，只留右侧运行数与收起箭头；软件名 / 图标是 Button，调用 `HarnessLink.open` 打开对应 app，行内其余区域和箭头只展开 / 收起该软件；`visibleTasks` 的空闲会话从 `prefix(2)` 收成 `prefix(1)`；`IslandViewModel.contentHeight` 的 tasks 从 160 提到 180，保证 ChatGPT 行完整落在可点击区域。`HarnessLink.focusChatGPT` 改为 `NSWorkspace.openApplication(activates:true)`，解决已运行的 ChatGPT 用 `activate` 不置前。
- 验证：/tmp/ai_tasks180_stable.png 同时看到 DeepSeek Harness（1 运行中 + UBC面试 空闲）和 ChatGPT（暂无会话）；点 ChatGPT 名称后日志出现 `ai board open app=com.openai.codex`，frontmost 变为 ChatGPT；点 DSH 组箭头可收起该组，截图 /tmp/ai_panel_collapsed_group.png。
- 充电：新增 `Power/PowerService.swift`，用 IOKit.ps 读 `isPluggedIn` / `isCharging` / `isFull` / `percentage`，注册 `IOPSNotificationCreateRunLoopSource` 并加 20 秒 timer；`levelColor` ≤20% 红、<80% 黄、其余绿。新增 `Island/ChargingViews.swift`：收起态 `ChargingEarsView` 左耳横向实心电池仓（无描边、彩色电量条、高光、小凸点），右耳粗弧环形电量 + 百分比 + 中心闪电；展开态 `ChargingPanelView` 灰色底圈 + 绿色 `AngularGradient` 进度弧 + 」正在充电 / 已充满「文案，充满保留 100% 环。`IslandRootView` 在接入电源时隐藏媒体 hero、显示充电耳朵；`ExpandedIslandView` 媒体页显示充电面板；`AppDelegate` 启动 PowerService。`ISLAND_CHARGING_DEMO=<pct>` 可模拟电量截图。
- 验证：49% 面板 /tmp/charge_panel_clean49.png，100% 面板 /tmp/charge_panel_100_final.png（文案「已连接电源，电池已充满」），收起态 49 / 15 / 100 截图 /tmp/charge_ears_final49.png、/tmp/charge_ears_final15.png、/tmp/charge_ears_final100.png，左耳电池特写 /tmp/charge_battery_crop.png；颜色红 / 黄 / 绿和充满对勾都符合。当前机器 39% 电池供电，真实插拔未测，只能靠 demo 环境变量验证动画。
- 版本 0.5.51 / build 66；本地 commit / tag，不 push GitHub，不推市场 PR。
## 0.5.52 充电 3 秒、电池图标与设置/日历收口（2026-12-03 下午）
- 用户 m23187 一次性要求：收起态左耳换成只保留电池图标；所有充电动画 3 秒后回到正常；设置里加「数字电量」；删掉「正在充电」下面一行小字；展开态在任何板块接入电源都先显示充电动画；删掉 AI 面板左上角收起图标；删掉导航栏左边及左耳/右耳小字；导航拖上去再移回来自动弹回；设置页与日历页高度和其他板块一致；提醒超过 3 条只显示 3 条并做列表折叠。
- Power/PowerService.swift 新增 showsCharging：只在「拔掉 → 接入」时触发一次，3 秒后自动收起；启动时已经插着电不打扰；ISLAND_CHARGING_HOLD=1 可保持画面截图。isPluggedIn 继续保留给内部状态。
- Island/ChargingViews.swift 左耳改用 SF Symbol battery.0/25/50/75/100percent 叠白色闪电，只留图标；右耳仍为环 + 可选百分比；新增展开态任意板块使用的大号 ChargingFlashView；删掉「连接电源，电量正在回升」/「已连接电源，电池已充满」小字；新增 @AppStorage("island.charging.showPercentage")，收起耳朵和展开充电画面都受「数字电量」开关控制。
- Island/ExpandedIslandView.swift 外层改成 ZStack：power.showsCharging 时在导航和所有板块之上盖一层 ChargingFlashView，3 秒后自动回到当前板块；IslandRootView 的耳朵/封面/任务条也改用 showsCharging，充电时不再和任务条、封面叠在一起。
- IslandViewModel 展开高度统一为 180pt（settings/calendar/tasks/media/weather 全部一样），窗口、设置和日历不再单独变高；设置页压缩为标题 + 已装载行 + 未装载行 + 两个开关 + 说明，删掉「导航栏」左边的说明、左耳/右耳小字和「已装载/未装载」左侧小字。
- 设置页新增「数字电量」开关（默认开），点开关立即写 UserDefaults，右耳百分比和展开充电画面同步显示/隐藏。
- SettingsDragState 改成「预览 + 弹回」：第一次进入已装载胶囊时拍下左右两组快照并实时替换；离开目标 0.12 秒内没落到目标就恢复快照；拖回未装载区立即恢复；真正松手才提交。NavigationSettings 新增 restore(left:right:)。实测把「投送」拖到「媒体」后移回，defaults 仍为 left=[media,calendar,weather]、right=[tasks]；直接松手则变为 left=[airdrop,calendar,weather]。
- AgendaView 默认只取前 3 条，超过 3 条显示「展开全部 N 条 / 收起」；展开后列表仍可在 82pt 高度内滚动；日历面板统一 180 高。
- TaskBoardView 删掉顶部右侧的整板收起箭头，只保留运行数；保留单个软件行的收起箭头。
- 验证：settings_clean.png、calendar_180.png、tasks_180.png、media_180.png 四个板块同高；charge_ears49_new.png 新电池图标；charge_flash_settings.png 设置页覆盖充电画面；flash_exp_1s.png / flash_exp_4s.png 证明 3 秒后回到设置；charge_3s_at1.png / charge_3s_at4.png 证明收起态 3 秒后回到媒体；charge_pct_off.png 证明关闭数字电量后右耳不显示百分比；agenda_expanded_new2.png 证明 5 条提醒折叠/展开；settings_snapback2.png 证明拖回后恢复。
- 本机当前电池供电，真实插电未测；充电态仍用 ISLAND_CHARGING_DEMO=49/100 模拟。版本 0.5.52 / build 67；只做本地 commit/tag，未 push GitHub 或市场。
## 0.5.53 左耳电池收小去描边（2026-12-03 下午）
- 用户 m23553：左耳电池图标不要线条，小一点。
- `ChargingViews.swift` 的 `batteryIcon` 从 SF Symbol `battery.*percent` 叠闪电改为自绘无描边实心电池：20.4×10.2pt 深色电池仓（white 13%）、彩色渐变电量条、1.6×4.2pt 凸点、6.8pt 白色闪电；去掉 symbol 描边，整体比原 25pt SF Symbol 小一圈。
- 验证：/tmp/battery_small49.png（49% 收起态），/tmp/battery_zoom.png 特写确认无描边。
- 版本 0.5.53 / build 68；只做本地 commit/tag，不 push GitHub 或市场。
## 0.5.54 左耳电池底色填充（2026-12-03 下午）
- 用户 m23625：彩色电量条要塞满底色，留白少一点。
- `ChargingViews.swift` 的电池仓底色从白色 13% 改为电量色渐变（顶部 55% / 底部 30%），电量条高度从 7.4 提到 9、宽度从 18 提到 19.2、左内边距从 1.2 收到 0.6；空余部分也是同色系，不再露出灰黑底。
- 验证：/tmp/battery_full49_zoom.png（加强底色前）、/tmp/battery_tint49_zoom.png（最终 49% 特写）。
- 版本 0.5.54 / build 69；只做本地 commit/tag，不 push GitHub 或市场。
## 0.5.55 展开高度恢复按板块伸缩（2026-12-03 下午）
- 用户 m23694：展开后默认高度做得和之前一样矮一点，展开后再延伸，切到其他板块依旧保持矮状。
- `IslandViewModel` 恢复分板块高度：`expandedHeight = 126`（媒体 / 天气），`settingsHeight = 196`（设置），日历 196，任务 180；`contentHeight` 按 section 返回，窗口的 fullHeight / targetFrame 都走它。`IslandWindowController` 原有的 `model.$section` 订阅在展开态调用 `animateFrame(expanded:true, notice:false)`，切板块时窗口高度跟着动画。
- 验证：临时 `ISLAND_SECTION_SWITCH=media` 钩子从设置页切到媒体，CGWindowList 窗口高度 294 → 224pt（内容 196 → 126pt），截图 /tmp/height_settings196.png、/tmp/height_media126.png；媒体页 126pt 仍能完整显示三行播放源并滚动。临时钩子验证后已删除。
- 版本 0.5.55 / build 70；只做本地 commit/tag，不 push GitHub 或市场。

## 0.5.56 设置矮态与日历折叠伸缩（2026-12-03 下午）
- 用户 m23991：设置页试 126pt，日历未展开保持 126pt，展开后再延长，列表可滚动。
- SettingsView 压缩：标题 12.5、导航组 28、胶囊 26、未装载 26、VStack 间距 2、页脚 8.5；126pt 下完整显示标题 / 导航 / 未装载 / 两个开关 / 说明，无裁切。
- IslandViewModel：settingsHeight 126；calendar 未展开走 expandedHeight 126，agendaExpanded 时 160；新增 agendaExpanded。
- AgendaView 改 @Binding expanded，默认 3 条，展开后显示全部、列表 maxHeight 100 可滚动；IslandWindowController 订阅 $agendaExpanded 动画改窗口高度，收起或切走时复位。
- MonthCalendarView 增加 compact：126 时日期行 13.2、数字 8.5、圆 12；展开后恢复 17 / 14。
- 验证：设置窗口 224（内容 126）、日历折叠 224、点「展开全部 5 条」后 258（内容 160），再点收起回 224；截图 /tmp/settings_126.png、/tmp/calendar_126.png、/tmp/calendar_expanded_160.png、/tmp/calendar_collapsed_again.png。
- 版本 0.5.56 / build 71；本地 commit/tag，不 push。

## 0.5.57 设置左右组间隔条增强（2026-12-03 下午）
- 用户 m24237：中间的间隔条明显一点。
- SettingsView 左右组之间的竖线从 1×28pt、white 12% 改为 1.5×30pt、white 26%，圆角 0.75；其他间距和 126pt 高度不变。
- 截图 /tmp/settings_separator.png。
- 版本 0.5.57 / build 72；本地 commit/tag，不 push。

## 0.5.58 AI 任务面板恢复 126pt（2026-12-03 下午）
- 用户 m24281：AI 任务面板平时也要 126pt。
- IslandViewModel 的 tasks 高度从 180 改为 expandedHeight 126；TaskBoardView 压缩间距：外层 7→3、组间 9→5、组内 5→3、任务行 5→3，去掉组头 1pt 垂直内边距；ExpandedIslandView 的 tasks 内边距从 top 6 / bottom 12 改为 top 3 / bottom 6。
- 验证：任务面板窗口 224（内容 126），DeepSeek Harness（运行中 + 空闲）与 ChatGPT「暂无会话」同屏完整显示；截图 /tmp/tasks_126b.png。会话更多时列表仍可上下滚动。
- 版本 0.5.58 / build 73；本地 commit/tag，不 push。

## 0.5.59 VPN 快捷入口与 RingBattery 电量（2026-12-03 傍晚）
- 用户 m24367：导航加 VPN 快捷方式，直接调度系统 VPN，显示最近 3 个配置、点击自动连接、显示使用时长；用 /Users/Admin/Documents/deepseek-harness/default-workspace/RingBattery.swift 做电量显示，>75% 绿色。
- 新增 IslandSection.vpn 和导航右侧固定盾牌（rightFeatures 之后、设置之前），VPNPanelView 全宽 126pt。VPNService 用 scutil --nc list/start/stop 读取系统 VPN 配置，UserDefaults 记录最近使用并排序，TimelineView + 3 秒轮询更新状态和连接时长；无配置时空态并提供「打开 VPN 设置」；ISLAND_VPN_DEMO=1 可演示 3 个节点和点击切换。
- 新增 Island/RingBattery.swift（移除 Xcode Preview，@State 改为 @StateObject，增加 showsDigits/full），替换收起态右耳环、展开态充电面板和 3 秒充电 flash；PowerService 阈值改为 >75% 绿色。
- 验证：VPN 空态 /tmp/vpn_empty2.png、演示 /tmp/vpn_demo2.png、点击切换 /tmp/vpn_demo_click.png；电量 49/75/80/100 截图 /tmp/ring_49_collapsed2.png、/tmp/ring_75.png、/tmp/ring_80.png、/tmp/ring_100_final.png。
- 限制：本机 scutil --nc list 当前没有系统 VPN 配置，真实连接/时长未测，只验证空态和演示；第三方客户端节点不在系统列表。
- 版本 0.5.59 / build 74；本地 commit/tag，不 push。

## 0.5.60 VPN 兼容、导航电量与图标（2026-12-03 傍晚）
- 用户 m23835：VPN 打开后岛里不显示；去掉 VPN 空态小字；VPN 图标改成参考图的深色圆角矩形 + 5 条白色竖条；充电数字 + 百分比不要碰环；VPN 加进设置里的导航；新增「显示电量」，导航栏加入电量图标后用环形电量常驻。
- VPNService 增加 scutil --nwi 兜底：refresh 同时读 --nc list 和 --nwi，parseTunnel 找「VPN server :」；若隧道存在但 --nc list 没有已连接服务，插入只读节点「系统 VPN」（id system-tunnel、controllable=false），点击/按钮改为打开系统 VPN 设置；真实 IPsec 客户端不再漏显示。
- VPNPanelView 增加 VPNGlyph（深色胶囊 + 5 条白条），header 和设置导航胶囊共用；删掉「最近使用」和空态「先在系统设置里添加…」小字；空态只留「系统 VPN 未配置」+「打开 VPN 设置」。
- NavigationSettings 增加 .vpn，最大 6 个、左 3 右 2；首次启动用 island.navigation.vpnMigrated 把 VPN 追加到右组（右组未满时），之后不再自动加回。设置页页脚改为动态「已满 N 个」。
- SettingsView 新增「显示电量」开关（默认开），和开机自启、数字电量同一行；VPN 胶囊用 5 条竖条图标。IslandNavBar 删除固定盾牌，VPN 作为普通 rightFeatures 项；开启显示电量时在设置齿轮前常驻 BatteryNavIcon（RingBattery compact，不显示数字，充电时带闪电）。
- RingBattery 100% 收紧字号并留白：check 0.145、数字 0.22、百分号 0.098，HStack 宽度 0.58 倍；ChargingViews 左耳改为 5 格电池（20.4×10.2 深色外壳 + 5 条圆角竖条，按电量点亮，未点亮 white 16%），删除小凸点和闪电。
- 验证：/tmp/vpn_real_060.png 空态无小字；/tmp/vpn_demo_060.png 演示节点；临时 ISLAND_VPN_NWI 注入 ipsec0 + VPN server 后 /tmp/vpn_synth_060.png 显示「系统 VPN / 已连接 / 设置」，证明 --nwi 解析链路可用，测试 hook 已删除；/tmp/settings_060b.png 三开关 + 右组 任务/VPN/设置 + 导航电量环；/tmp/nav_battery_060.png 媒体页 4 个右耳图标不拥挤；/tmp/ring100_060.png 100% 不贴环；/tmp/battery49_060.png 左耳 5 格。
- 限制：真实系统 VPN 当前未连接，scutil --nwi 只有 en0，无法真机验证第三方隧道；pmset 当前 AC attached 90% 且 not charging，充电仅 ISLAND_CHARGING_DEMO 模拟。
- 版本 0.5.60 / build 75；本地 commit/tag，不 push。

## 0.5.61 歌词平滑与网易云切换复核（2026-12-03 傍晚）
- 用户 m24739：网易云歌词有时候会乱跳，是否音乐类软件共通 bug；另有播放无声音 bug。
- 根因：网易云进度条每秒只回传一次且会重复（CDP 采样 6.076/6.076/6.076/7.056…，每值重复 3–4 次）。旧 applyNetease 每次状态变化都把 baseElapsed/baseStamp 重置为回传值，本地时钟每秒被拽回旧位置，歌词索引来回跳；属于岛侧通用实现，不是歌词文件。
- MediaController 修复：applyNetease 保留本地时钟，只有换歌、首次接管、暂停、2 秒内无手动跳转且偏差 >1.6 秒时才对齐；tick 从 0.3 秒改 0.12 秒；seek 先记 lastNeteaseSeekAt；toggle 先锚定 baseElapsed，并在 2.2 秒后复核、必要时补发一次，再 2.0 秒仍不一致就回滚 UI 到实际播放状态。
- 验证：debug 播放「玩世不恭」，日志 index 25(53.28) → 33(69.45) 单调递增，间隔 1.9–2.2 秒，无回跳；截图 /tmp/lyrics_smooth_1.png。
- 无声：系统输出音量 0（output muted=false）；CoreAudio 显示网易云进程 IsRunningOutput=true。把系统音量临时调到 30 能正常验证，随后恢复 0。结论是系统音量导致，不是岛或网易云播放链路；岛不修改系统音量。
- 版本 0.5.61 / build 76；本地 commit/tag，不 push。

## 0.5.62 设置页脚与天气占位清理（2026-12-03 晚）
- 用户 m25142：设置页最下行小字删掉；天气没加载出来时右边板块的小字删掉。
- SettingsView 删除动态页脚（“已满 N 个 · 拖到已装载按钮上直接替换” / “同组拖动排序 · 拖到已装载按钮上替换”），仅保留出错时才出现的错误行；126pt 高度与三个开关布局不变。
- WeatherPanelView 的 WeatherDetailView 在 now 为空时不再显示“系统天气读到后这里显示实况”，只保留低透明度 location.slash 占位图标。
- 验证：debug 设置页 /tmp/settings_no_footer_062.png 无页脚；天气加载后 /tmp/weather_load_3.png 正常。
- 版本 0.5.62 / build 77；本地 commit/tag，不 push。

## 0.5.63 设置导航精简（2026-12-03 晚）
- 用户 m25256：设置的导航胶囊不要列在胶囊行里；数字显示那个胶囊删掉。
- SettingsView 移除右组固定的「设置」胶囊，右组只列实际装载的导航键；设置仍由顶部齿轮进入。groupBlock 去掉 withSettings 参数。
- 删除「数字电量」开关，设置页只保留「开机自启」「显示电量」两个开关；百分比继续由 island.charging.showPercentage 控制（默认开），只去掉入口。
- 验证：debug 窗口 126pt，右组只剩 任务 / VPN，两个开关；截图 /tmp/settings_no_settings_pill_063.png。
- 版本 0.5.63 / build 78；本地 commit/tag，不 push。

## 0.5.64 VPN 历史/节点区分与接电闪电（2026-12-03 晚）
- 用户 m25363：VPN 保留历史使用的最近 3 条，在岛内不打开设置就能打开/关闭，各个节点做区分；接电时环形电池中间加一个纯白闪电图标。
- VPNService 新增 isHistorical；apply 合并当前 scutil 节点与最近使用历史，补到最多 3 条；无当前配置时也保留历史，header 显示「未配置」；连接状态即使来自系统设置也写进最近使用（内部最多存 10，展示 3）。
- VPNPanelView 每行增加稳定的双字母标识（Tokyo → TO、Los Angeles → LA）和不撞色的强调色；已连接行高亮；行内「连接 / 断开」直接调 scutil，历史不可用节点显示「设置」跳系统 VPN 设置。
- IslandNavBar 的 BatteryNavIcon 改为 isPluggedIn && !isFull 时传 charging，接电但未充电也显示环心闪电；RingBattery 闪电改为纯白。
- 验证：demo 点 Singapore 连接后行状态切到已连接、按钮变「断开」；历史模式 /tmp/vpn_history_064b.png；接电 90% 设置页环心白闪电 /tmp/settings_battery_bolt_064.png。测试用的 island.vpn.recent 已清空。
- 版本 0.5.64 / build 79；本地 commit/tag，不 push。

## 0.5.65 充电条沿弧滑动（2026-12-03 晚）
- 用户 m25561：显示充电动画时，做一个条子沿弧度环绕走到对应位置的动效。
- RingBatteryAnimator 新增 sweepProgress / sweepGeneration / didSweep；RingBattery 只在 expanded（pointSize >= 52）且 charging 时绘制一段白色圆头条，沿与进度环相同的路径从 0 滑到当前电量，端点带白色光晕；compact 耳朵不画。
- 用逐帧 Task 循环（140ms 延迟 + 1.45s easeOutCubic）推进 sweepProgress，而不是 withAnimation；原因：充电覆盖层可能先在收起态窗口构建，SwiftUI 事务会在窗口展开前提交终值，实测看不到条子移动。charging 变 false 或重新触发时用 sweepGeneration 取消旧循环并复位。
- 验证：临时重复触发钩子录屏 /tmp/sweep_timer.mov，帧序列 /tmp/sweep_timer_contact.png 可见条子从顶部沿弧走到 49% 位置；49% 终态 /tmp/final_sweep49_big.png；100% 充满 /tmp/final_sweep100_big.png 显示勾且无白色条。临时钩子已删除。
- 版本 0.5.65 / build 80；本地 commit/tag，不 push。

## 0.5.66 充电提醒、灰闪电与系统代理（2026-12-03 晚）
- 用户 m25083：白色条子整体沿弧移动；充到设定容量时岛内提醒；系统设置开启的网络配置要能收到；环心闪电改灰；删掉充满勾。
- RingBattery 的白色电量条改为固定长度 Capsule 作为一个整体沿弧移动（不再用 trim 逐渐变长）；中心两处 checkmark 删除，数字旁和 compact 中心的闪电改为灰色（Color(white: 0.64)），full 展开只显示 100%。
- 设置页标题行右侧新增充电提醒目标：80% / 90% / 100% / 关，存在 UserDefaults island.charging.reminderLevel，默认 80，不增加设置页高度（仍 126pt）。
- PowerService 新增 onChargeTargetReached；evaluateChargeReminder 在 isPluggedIn 且 previous < target <= percentage 时触发一次，不要求 isCharging；拔电重置 lastPercentage/remindedTarget。IslandNoticeKind 增加 charge，ChargeNoticeView 显示「已充到 N%」+「充电提醒」，复用 56pt 岛内提示 4.6 秒。
- VPN 增加只读系统代理检测：refresh 执行 scutil --proxy，解析 PAC / SOCKS / HTTPS / HTTP；命中时插入「系统代理」行（PX、detail、已开启），点「设置」打开网络设置。当前系统里 scutil --nc 为空，Wi-Fi 的 PAC URL 未启用，所以真实网络配置仍未定位；这部分是代理/PAC 的兜底。
- 验证：/tmp/charge_066_big_check.png 展开 49% 环 + 灰色闪电 + 无勾 + 白色胶囊；/tmp/charge_066_notice80_settled.png 岛内「已充到 80%」；/tmp/vpn_proxy_066.png 系统代理行（当时 badge 仍 SYS，之后代码改为 PX）。真实插电未测。
- 临时测试钩子 ISLAND_CHARGE_REMINDER_TEST、ISLAND_VPN_PROXY_TEST 已删除，发布前需 strings 确认无残留。
- 版本 0.5.66 / build 81；本地 commit/tag，不 push。

## 0.5.67 彩色进度弧从起点长到当前电量（2026-12-03 晚）
- 用户 m26175 澄清：要动的是带颜色的底条，从起点移动到对应位置，不是 0.5.66 的白色胶囊。
- RingBattery 删除 sweepBar 白色胶囊；充电且 expanded（pointSize >= 52）时，彩色进度弧本身按 sweepProgress 从 0 长到当前电量，圆头就是移动中的彩色条；光晕与主弧共用同一进度。
- sweepProgress 存的是弧长比例（0...target），新增 sweepArcProgress 先归一化为 target 的比例，避免二次乘 target；非充电/紧凑环仍直接显示 drawnProgress。
- 验证：/tmp/sweep067_contact.png 第 4–11 帧可见黄色弧从顶部一小段逐步长到 49%，全程无白色条；真实插电仍未测，当前电池供电。
- 版本 0.5.67 / build 82；本地 commit/tag，不 push。

## 0.5.68 切换播放源不激活桌面应用（2026-12-03 晚）
- 用户 m26476 要求：一个播放器在播放时，点另一个媒体源只在岛内切换显示，不做桌面应用切换；m26485 补充「点击播放才显示窗口桌面」。
- MediaController.selectSource 删除 activateSourceApp(id) 调用和整个 activateSourceApp 方法；现在只设置 preferredID 并 recompute，不 openApplication、不 NSRunningApplication.activate。点当前源也直接返回，不再把窗口带到前台。
- rebuildSources / applyPreferredPlaceholder 注释同步改为「只切岛内显示」，占位仍是「已切换 · 播放后显示内容」，6 秒无声自动撤掉；真正播放仍由用户在播放器里点播放。
- 验证：grep 确认 activateSourceApp 与 activate 调用已从 selectSource 移除；构建通过。未做双播放器真实点击测试。
- 版本 0.5.68 / build 83；本地 commit/tag，不 push。

## 0.5.69 修复 B站暂停状态与网易云手动切换（2026-12-03 晚）
- 用户反馈：B站暂停后岛内仍显示正在播放；点网易云岛内没反应。
- MediaController.applyActivity：同一 B站视频不再因为 hasAudio 把 rate 改回 1；改为 if sameContent, nowPlaying.rate > 0 || isBili，播放/暂停交给 refreshBili 的进度位移判断，这里只更新 AX 时间。
- ExpandedIslandView.secondaryMediaTitle：外部源没有内容标题、且 track.isPlaying 为 false 时显示「已暂停」，不再显示缓存的「正在播放声音」。
- applyPriority 手动选网易云：去掉 activity == nil 条件；只要网易云有曲目且进程在，就 applyNetease，即使 B站/别的声音还在。B站暂停但音频活动滞留时点网易云也能切过去。
- 验证：B站暂停时岛内按钮是播放三角（rate=0），修复前副标题仍是「正在播放声音」，截图 /tmp/bug_expanded.png 定位；0.5.69 构建安装后点网易云，/tmp/bili_selected_069.png 显示暂停曲目「等一朵云减速」。未做完整真实双播放器回归。
- 版本 0.5.69 / build 84；本地 commit/tag，不 push。

## 0.5.70 充电提醒直接跟随系统充电上限（2026-12-03 晚）
- 用户 m26782：充电设置直接访问「设置」里的数据；改完告诉他重拍演示图。
- 确认 macOS「电池」的充电上限在 com.apple.batteryui.charging.mac 域，键 com.apple.batteryui.charging.mac.prior.limit；本机当前为 90，pmset -g batt 同步显示 90% AC attached、not charging。
- PowerService 新增 @Published systemChargeLimit 与 effectiveChargeLimit（读不到时仍按 80 兜底）；update() 每次读 CFPreferencesCopyAppValue；evaluateChargeReminder 改为使用 effectiveChargeLimit。删除旧的 island.charging.reminderLevel 读写。
- SettingsView 删除 80/90/100/关 胶囊控件，标题行右侧改为只读「系统上限 90%」，直接显示系统值；不再在岛里维护第二套容量。
- 验证：安装 0.5.70 后设置页显示「系统上限 90%」，截图 /tmp/settings_070_crop.png。真实充电到 90 的提醒仍未实测（当前电池 90% 且系统已停止充电）。
- 版本 0.5.70 / build 85；本地 commit/tag，不 push。
- 演示图已用 0.5.70 重拍 14 张（新增 island-charging.png），统一桌面壁纸背景；README 增加「演示」gallery。

## 0.5.71 独立 DMG 与同一份 app 交付（2026-12-03 晚）
- 用户 m27638 / m27690 / m27692：文字排版要干净、更新包体和演示图并上线；同时提供不依赖 DSH 的安装包，独立版保留 AI 任务，DSH Market 仍能搜到。
- 插件形态不变：index.js + cordis.patch.yml + vendor/DynamicIsland.app，Market 条目继续指向本仓库；新增 app/scripts/build-dmg.sh，把同一份 app 打成 DynamicIsland-<version>.dmg（app + /Applications 软链）。
- build-app.sh 的 codesign 补 --keychain "$SIGN_KEYCHAIN"；固定身份 DynamicIsland Dev，避免默认钥匙串搜索不到证书。
- 版本 0.5.71 / build 86；vendor 与 /Applications 均为同一构建，4.0 MB；DMG 1.5 MB，SHA-256 554f85368ffd2b0c7ef224fa9973d33c8086c0c9d74c7a462247e2385c74a3be。
- 验证：codesign --verify --strict --deep 通过，DMG 挂载后 app 版本 0.5.71/86；从 DMG 直接 open 启动成功；npm pack dry-run 含 9 个文件；node --check index.js 通过；二进制无测试钩子。
- 独立 DMG 与插件共用同一 app，AI 任务面板保留；HarnessService 读 ~/.dsh 会话缓存，ChatGPTActivity 读本地日志，不再把 DSH 当启动前提。
- 文档：README 增加两种安装方式与 DMG 构建；market yml 改为 0.5.71；演示图沿用 0.5.70 重拍的 14 张。

## 0.5.72 网易云恢复播放的无声窗口（2026-12-03 晚）
- 用户 m28079：网易云偶现「显示在播放、过一会才有声」，同一段时间歌词跳。
- 根因：网易云恢复后 UI 先显示 playing，但进度约 3 秒不动；旧实现用本地墙钟先走，1.6 秒偏差又反复对齐，歌词因此先跑后回跳。
- MediaController 新增 neteaseAwaitingStart：点播放后冻结进度和歌词，直到网易云进度比点击位置前进 0.2 秒，或 3.5 秒超时；tick 在冻结期间不推进。
- shouldSnap 改为非对称：只在换歌、播放状态变化、或用户拖动/外部大幅跳转（落后 5 秒或超前 2 秒）时对齐，普通重复旧值不再回拉。
- verifyNeteaseToggle 延迟 2.2→3.0 秒，并先看进度：已前进 0.25 秒就视为已播放/已暂停，避免 UI 慢半拍时二次点击。
- 验证：暂停 3 秒截图 sha256 相同，歌词索引不变；恢复后歌词 13→16 单调，无回跳；正常播放 15 次采样单调；实测恢复后网易云进度停约 3 秒，岛内在 `netease start confirmed` 前冻结，之后继续。
- 版本 0.5.72 / build 87；本地构建通过，DMG 1.5 MB（app/build/DynamicIsland-0.5.72.dmg，SHA-256 7b224d13c80df0f152a9bc3a816b0dd0aa8b1b714cbfc592006f713c8d3466f1），未 push。

## 0.5.73 环形电量悬停提示（2026-12-03 晚）
- 用户：指针悬浮环形电量时显示「剩余电量～%」，按苹果 UI 风格。
- BatteryNavIcon 增加 200ms 延迟的悬停标签：11pt、白色文字、深灰圆角 5pt、细描边、轻阴影；淡入淡出，不参与点击命中。
- 悬停状态放在 BatteryHoverModel（ObservableObject）里，因为 Command Line Tools 缺 SwiftUI 宏插件，@State 无法编译。
- 验证：设置页悬停环形电量显示「剩余电量 79%」，移开指针后立即消失。
- 版本 0.5.73 / build 88；构建、安装与 vendor 同步更新，DMG 1.5 MB（app/build/DynamicIsland-0.5.73.dmg，SHA-256 45768fcfe3cc00aa33bdc4387175b35322d90508ebb9ac5d12edbcfaa5c16ab2），未 push。

## 0.5.74 网易云歌词对齐到行首时间（2026-12-04）
- 用户 m29360：网易云的歌词显示有延迟。
- 根因：网易云进度条 UI 约每 0.96 秒更新且值量化，原来 1 秒轮询只能拿这个进度，歌词高亮靠本地时钟校准，换行逐句滞后 1–2 秒。
- NeteaseBridge 改读 `ul.lyric li.line.current` 的 `data-time`（当前行起始时间，与 LRC 完全一致），0.3 秒轮询；MediaController 在行时间前进时把本地时钟钉到行首，换歌重置，避免新歌沿用旧行。
- 验证：450ms 与 250ms 延迟截图各 3 次全部对齐；250ms release 三次（我们俩一起加油 150.25、要一起冲出去 151.46、别只会对我着发火 152.74）正确；换歌 买如意 进度 0:01→0:01→0:03，无跳变。
- 版本 0.5.74 / build 89；vendor 同步 0.5.74；DMG 1.5 MB（app/build/DynamicIsland-0.5.74.dmg，SHA-256 062621df4b76d3039b80902472186ef0c16edc33a88b9f7a4047a42c7fdfee1e），未 push。

## 0.5.75 左右耳导航可互相拖动（2026-12-06 晚）
- 用户 m29484：设置里的左耳、右耳导航也应该可以随意调换顺序。
- NavigationSettings 增加跨组逻辑：目标耳未满时插到落点前，满了就和落点按钮换位；新增 move(_:to:) 支持拖到空耳；applyBoth 同时更新两组并只 persist 一次。
- SettingsView 的空耳投放现在也接收已装载项；胶囊帮助文案改为「拖到另一只耳朵会插位或换位」；README 导航说明同步。
- 验证：独立模型测试覆盖未满插入、满组换位、同组排序、空耳迁移，全部通过；设置页左 2 右 2 布局截图正常；release 构建 13.57 秒通过，签名 DynamicIsland Dev。真实鼠标拖拽路径沿用现有 onDrag/onDrop，未做自动化鼠标拖拽。
- 版本 0.5.75 / build 90；已安装 /Applications，vendor 同步；DMG 1,541,977 字节，SHA-256 d04d057048f2938ba7ccfeda1ef39f064eb3b18365c564f0c58b3cfa59b1aa00。
## 0.5.77 相机板块与独立包内 CamShot（2026-12-07 晚）
- 顶部导航新增相机：左列是 CamShot 实时取景，右侧是快门、最近照片和「相册 / CamShot / 设置」，照片存到 ~/Pictures/CamShot（按日期分目录）。
- app 里随包带一份 CamShot（MIT，468K）；本机已经装了 CamShot 时优先用已装的那份，也可以用 CAMSHOT_APP 指定。取景只在板块打开时运行，切走或退出释放，强杀残留下次启动清理。
- 权限：内嵌 CamShot 的取景请求会被 TCC 归到宿主灵动岛名下，所以宿主 Info.plist 必须有 NSCameraUsageDescription；第一次打开弹「灵动岛」想访问相机，系统设置里也是灵动岛，不是 CamShot。
- 验证：debug 与 release 都用随包 CamShot 跑通取景和快门；release 安装 /Applications 后版本 0.5.77 / build 92，vendor 同步，签名校验通过；DMG 1.7 MB（app/build/DynamicIsland-0.5.77.dmg，SHA-256 fba15af131c558bafaa78a5e05c3c58fbd396c08e8dcdecfb0bf615fdfbf5298）。
- 本版同时包含 0.5.76 的音波颜色跟随封面与播放源修复。

## 0.5.78 收起态悬浮歌词胶囊与展开/收起衔接（2026-12-07 晚）
- 用户要求把辅设计已经验证的胶囊改动整合进独立包；本版只收拢辅设计 04f07b0..c2e2c9d 的胶囊相关改动，不包含总设计正在做的三款音乐 App MediaRemote 适配（那批改动已 stash，未进入本版）。
- 收起态岛下方独立胶囊：30pt 高、上下 15pt 圆角（A 方案），底角与收起态岛体连续；链接优先，没有链接时显示当前歌词；超宽歌词向左循环，短句整体居中。
- 展开时 0.5s 剥离：胶囊临时提到岛体上方，始终贴在岛体可见底边下方 8pt，跟随岛体长高下沉，同时缩小、倾斜、淡出；收起时 0.4s 浮出：胶囊顶部先伸进展开岛底 12pt，由岛体盖住，再随岛体收缩浮出并淡入；capsulePeeling/capsuleRevealing 防止动画重入，岛体提示时长与胶囊共用节拍。
- 设置页导航拖拽只在松手时重排，拖动中只高亮落点；导航两组宽度固定，避免拖动时左右布局和投放目标抖动。
- 验证：工作源码 HEAD c2e2c9d，发布仓库 app/ 全量同步 Sources/Resources 后 release 构建 15.92 秒通过，签名 DynamicIsland Dev；安装 /Applications 后版本 0.5.78 / build 93；启动截图显示任务条与下方歌词胶囊正常；DMG 已 hdiutil verify 并挂载确认 App 版本、Applications symlink 和内置 CamShot。详细逐帧/录屏验证沿用辅设计在 0.5.78 的测试记录。
- 独立包：app/build/DynamicIsland-0.5.78.dmg，1,943,782 字节，SHA-256 cc7e3306872d7ee537de80da423feab1ce5f100240d46d22feec9ee4d0d567cb；vendor/DynamicIsland.app 同步 0.5.78/93。
- 本版包含 0.5.77 的相机板块与随包 CamShot，以及 0.5.76 的音波颜色/播放源修复。
