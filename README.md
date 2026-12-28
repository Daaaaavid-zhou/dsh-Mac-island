# dsh-Mac-island

mac 的灵动岛：贴在刘海上的常驻胶囊。左耳是专辑封面，右耳是随封面变色的音波；插上电源时左耳显示电池，右耳显示环形电量与百分比。播放时岛下方还会浮出一条独立歌词胶囊；展开时从岛底剥离并淡出，收起时再从岛底浮出。

悬停展开成一块面板：左边控制播放，右边滚动歌词；顶部图标切换日历与提醒、未来 5 天天气、本机 AI 任务；齿轮在岛内打开设置，可拖动排序、开关开机自启和导航栏电量。

把文件拖上去松手就是隔空投送。除网易云外，哔哩哔哩、QuickTime、QQ 音乐、酷狗音乐、IINA、浏览器等出声时也会出现在岛上；Apple Music / Spotify / QQ 音乐 / 酷狗音乐可显示完整曲目、封面与进度并控制播放，QQ 音乐 / 酷狗音乐还带歌词。

![dsh-Mac-island](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-music.png)

> A Dynamic Island for the macOS notch: NetEase / Apple Music / Spotify / Bilibili playback with scrolling lyrics, calendar and reminders, five-day weather, DSH / ChatGPT task progress, a charging ring with a reminder at the system charge limit, drag-to-reorder settings, VPN/proxy status, and drag-and-drop AirDrop.

## 功能

| 板块 | 能做什么 |
|---|---|
| 收起态 | 贴住刘海的胶囊；左耳封面、右耳音波（暂停时定格成静止的柱子），音波颜色取自当前封面主色；无刘海 Mac 也按同一套 37.5pt 高、18.75pt 底角绘制，不会缩成 24pt 小胶囊 |
| 展开动效 | 展开和收起走同一条进度时间轴（展开 0.42 秒、收起 0.30 秒）：窗口、封面、音波、面板内容和岛下方歌词胶囊同一个节拍，中途反向不跳帧；启动时预先建好展开界面，展开过程不再卡顿 |
| 屏幕适配 | 以 1710pt 宽的 MacBook Air 13.6 为设计基准，其他尺寸的 MacBook 按屏宽 / 1710 等比缩放岛上所有尺寸（限制在 0.72–1.25 倍）：展开面板、收起胶囊、字号、图标、封面、音波、下方歌词胶囊和任务条一起缩放，圆角与命中区域同步；物理刘海宽度和菜单栏高度保持系统真实值，无刘海屏按设计稿兜底。13.3 英寸 1440pt 屏约 0.84×，14 英寸 1512pt 屏约 0.88×，16 英寸 1728pt 屏约 1.01× |
| 媒体播放 | 封面 / 歌名 / 歌手、进度条（点哪儿跳哪儿，也能按住拖）、上一首 / 播放暂停 / 下一首；展开时按空格键播放 / 暂停，按 ⌘← / ⌘→ 上一首 / 下一首（正在输入日程标题时不会拦截，空态或外部视频源不响应换曲） |
| 播放源切换 | 点封面，当前唱片留在原位，最近播放源图标从唱片后向右滑出（可横滑），点一下切过去；没有歌曲时左列保持播放页的进度条和暂停按钮（置灰），封面位置换成横向圆形软件列表：网易云音乐固定第一，接着是本机已安装的其他音乐软件（Apple Music、QQ 音乐、Spotify、酷狗音乐、酷我音乐，没安装的不显示），再接最近用过的播放源；点图标打开或激活对应软件，右栏显示「暂无歌词」 |
| DSH 任务 | 顶部最右的柱状图标：列出正在跑的 Harness 会话（任务名 + 第几步 + 待办完成比例的进度条，末端收成白色渐变、顶着一个和条等高的方块亮点），空闲会话补位；有任务运行时收起态也会向下长高，左侧任务名、底部同款圆角进度条（刚开始先显示一段起步进度再缓慢增长，任务结束时加速补满、变成成功绿，再接完成提示）；多任务时再长 8pt，当前轮播任务后叠两层虚影并显示「还有 N 个」，每 6 秒切换到下一条运行中任务；任何一个任务先跑完都先补满绿条再弹提示，剩下的任务随后接回；点任务行会跳到对应会话 |
| ChatGPT 状态 | 桌面端 ChatGPT（Codex）开始生成后，收起态同样出现「ChatGPT · 对话标题 / 正在生成」和进度条；完成时补满变绿并显示完成提示，轮次结束后约 1 秒内出现。状态来自本地 Codex 的 turn 日志，不上传内容 |
| AI 任务面板 | 点柱状图标展开：按本机实际安装的 AI 客户端分组（DSH、ChatGPT、Claude、Perplexity、Gemini、Copilot、Cursor…），有会话的显示任务，没有会话的显示「暂无会话」；点软件名 / 图标打开对应应用，点行内其他区域或右侧箭头展开 / 收起该软件的会话，不会整行跳转；顶部只保留运行数，不再有整板收起；列表可上下滚动 |
| 设置与导航 | 最右齿轮在岛内展开设置页：导航分上下两行，上行为已装载，再按左耳 / 右耳分两组，下行为未装载；最多同时 6 个功能键（左耳 4 个、右耳 2 个），设置键固定在顶部齿轮。拖动即可排序（其余按钮实时让位）；把未装载按钮拖到已装载按钮上会原位替换，没松手就移开会自动弹回；已装载按钮也能拖到另一只耳朵，目标耳朵没满就插到落点，满了就和落点按钮换位。媒体、天气和设置保持 126pt 矮态；日历未展开也是 126pt，点「展开全部」后延长到 160pt 并让日程列表滚动；AI 任务面板也是 126pt，列表可上下滚动。切回其他板块会缩回矮态。调整立即保存。设置里还有「开机自启」「显示电量」两个开关，右上角会显示系统「电池」里的充电上限，充到上限时提醒；指针悬停导航栏的环形电量会显示「剩余电量 N%」；拖动走窗口内手势，App 在后台也能拖，不依赖它是否在前台 |
| 相机 | 顶部相机图标：左列是 CamShot 实时取景，右侧是快门、最近照片和「相册 / CamShot / 设置」；照片存到 `~/Pictures/CamShot`（按日期分目录），按快门后缩略图和文件名立即更新；取景只在相机板块打开时运行，切走或退出就释放。随 app 带一份 CamShot，本机已装时优先用已装的 |
| VPN | 顶部 VPN 按钮：列出最近使用的 3 个系统 VPN 配置，点行内「连接 / 断开」直接开关，不用进系统设置，并显示本次连接时长；每个节点有独立的双字母标识和颜色。最近用过、但系统列表里已消失的节点会保留为「最近使用 · 不可用」，点「设置」可打开 VPN 设置；没有配置也没有历史时显示空态。系统配置来自 macOS `scutil --nc`；第三方客户端建立的 IPsec 隧道会通过 `scutil --nwi` 识别为「系统 VPN」，只读状态、不能从岛上断开；系统设置里启用的代理 / PAC 会显示为只读「系统代理」，点「设置」打开网络设置 |
| 任务完成提示 | 任何 Harness 会话或 ChatGPT 对话跑完，岛会临时长高一点，在岛内显示「任务完成」提示（任务名 + 绿勾），4.6 秒后缩回收起态；点提示会跳到对应会话，不弹独立窗口 |
| 其他播放器 | 主流音乐 / 视频播放器（白名单 + music/video 分类）：应用图标 + 视频名/网页标题 + 应用名 + 音波，暂停时保留最后一帧，播放器退出后消失；剪辑、会议这类软件不上岛。哔哩哔哩桌面端额外支持播放/暂停和进度展示（不提供岛上拖动跳转）；Apple Music / Spotify / QQ 音乐 / 酷狗音乐 走脚本，能显示完整曲目、封面并控制播放（QQ 音乐 / 酷狗音乐还有歌词）；其他来源没有曲目信息，不出歌词、也不能控制 |
| 歌词 | 自动匹配并滚动，当前行 14.5pt 加粗、其余行半透明，上下渐隐；自动跳过作词作曲制作信息行；网易云优先用页面里的当前歌曲 ID 精确取词，拿不到 ID 再走云搜索；搜索按歌名、歌手、时长、专辑和 Live / 伴奏 / Remix 等版本标记综合打分，不再只取第一条，QQ 音乐和酷狗也会依次尝试前几个候选；完整「歌名 + 歌手」搜不到时会退到「歌名 + 第一位歌手」；网易云进度条刷新慢，岛内用本地时钟平滑；换行按歌词页的当前行起始时间校准，0.3 秒轮询，延迟不会逐行累积；恢复播放后先等网易云进度真正前进，短暂无声时歌词不会先跑 |
| 悬浮歌词 | 收起态播放且匹配到歌词时，岛下方浮出一条独立胶囊：链接优先，否则显示当前歌词；30pt 高、上下 15pt 圆角，与收起态岛底对齐；超宽歌词向左循环滚动，短句整体居中。展开时胶囊从岛底剥离、跟着岛底边下沉并淡出；收起时先从岛底浮出再淡入，和岛体同一个缓动节拍 |
| 播放模式 | 控制栏最右的按钮，按一下在列表循环 / 单曲循环 / 随机播放之间切换，图标实时同步 |
| 日历 | 顶部点日历图标，左列变月历（‹ › 翻上下个月，点任意一天），右列显示那天的日程；节假日整段标橙、节气不着色，有日程的日期下方有绿点；点「今日日程」以下的任意空白处就能在当天新建日程，标题就地输入、不弹白框，输入后才出现起止时间，两段时间都能改；鼠标悬停日程行时行尾出现垃圾桶，点一下直接删除；离开本月后可「今天」一键回来 |
| 提醒与日程 | 右列同一条「今日日程」：EventKit 日程 + 系统提醒事项，只显示当天、未完成的提醒。有时间的提醒按当天时间轴排序，到点后才出现；没写时间的提醒只显示内容、不显示时间。默认只显示前 3 条，超过 3 条可「展开全部 / 收起」；行尾垃圾桶删除，系统「提醒事项」同步删除；在系统里删掉，岛内也会立即消失 |
| 天气 | 顶部点太阳图标，左列是未来 5 天：高低温折线、每天的最高/最低温与天气图标；右列是当前温度、今天高低温、今天的穿衣建议、体感/湿度/风速/降水，后两行贴近当前温度。只按定位当前位置请求 Open-Meteo，不读系统「天气」；定位被拒绝或接口失败时显示错误。城市取定位反查的区名 |
| 充电 | 收起态：接入电源后左耳显示 5 格电池图标 3 秒，右耳环形电量（复用 RingBattery）+ 百分比 + 环心灰色闪电；充满（100%）或普通模式下其余电量为绿色，20% 及以下显示红色（无论是否开启低电量模式），低电量模式下其余电量显示黄色。展开态：无论在哪个板块，接入电源都会覆盖 3 秒灰色底圈 + 彩色进度弧，彩色进度弧从起点沿弧线长到当前电量位置，圆头就是移动中的彩色条，然后回到原内容；达到系统充满容量显示「已充满」，不画勾。充电提醒直接跟随系统「电池」里的充电上限，越过上限时岛内弹一次「已充到 N%」提示（电池图标为绿色），4.6 秒后消失。「显示电量」控制导航栏右侧是否常驻环形电量，接电时环心显示灰色闪电；插拔电源和电量变化实时更新 |
| 隔空投送 | 从 Finder 把文件拖到岛上 → 出现「松开后隔空投送 N 个文件」→ 松手弹系统 AirDrop 面板；也可以点右上角图标选文件 |

## 演示

以下为各板块的实际画面，背景统一使用 macOS 桌面壁纸。

| | |
|---|---|
| ![收起态：B站播放中](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-collapsed.png)<br>收起态：B站播放中 | ![收起态：任务运行中](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-taskbar.png)<br>收起态：任务运行中 |
| ![网易云：封面、进度与滚动歌词](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-music.png)<br>网易云：封面、进度与滚动歌词 | ![Apple Music：完整曲目](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-apple-music.png)<br>Apple Music：完整曲目 |
| ![哔哩哔哩：标题与进度](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-bili.png)<br>哔哩哔哩：标题与进度 | ![QuickTime：外部播放器](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-external.png)<br>QuickTime：外部播放器 |
| ![播放源选择](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-picker.png)<br>播放源选择 | ![日历与今日日程](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-calendar.png)<br>日历与今日日程 |
| ![展开全部日程](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-agenda.png)<br>展开全部日程 | ![未来 5 天天气](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-weather.png)<br>未来 5 天天气 |
| ![接入电源：环形电量与充电动画](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-charging.png)<br>接入电源：环形电量与充电动画 | ![AI 任务面板](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-tasks.png)<br>AI 任务面板 |
| ![任务完成提示](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-toast.png)<br>任务完成提示 | ![隔空投送](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-drop.png)<br>隔空投送 |

## 要求

- macOS 14+，Apple Silicon
- DeepSeek Harness 桌面版：只影响插件安装方式，独立 DMG 不需要
- 想看 AI 任务：本机装 DSH 或 ChatGPT 桌面端至少一个；其他 AI 客户端只显示入口
- 想用完整的曲目信息与歌词：本机装网易云音乐（见下文「网易云怎么接」）；QQ 音乐 / 酷狗音乐也提供完整曲目、封面、歌词与控制，无需额外配置；Apple Music / Spotify 提供完整曲目、封面与控制，但不带歌词
- 想显示正在播放的视频名 / 网页标题、控制哔哩哔哩桌面端、点任务行 / 完成提示跳到 DSH 对应会话，或使用展开态媒体快捷键（空格 / ⌘← / ⌘→）：需要「辅助功能」授权（系统设置 → 隐私与安全性 → 辅助功能，新版 macOS 叫「设备控制和数据访问」）。第一次播放外部媒体或第一次跳会话时会提示一次；不给也能用，只是标题退回应用名、B站只能显示不能控制、跳会话只聚焦 DSH 主窗口、快捷键不可用
- 想看 ChatGPT 桌面端的生成状态：本机装 ChatGPT 桌面端并登录；岛读取它本地的 turn 日志，不需要额外授权，也不会上传内容
- 用 Apple Music / Spotify 的完整曲目与控制：第一次读取时会弹「自动化」授权（系统设置 → 隐私与安全性 → 自动化），允许后不再提示；拒绝后岛仍能在应用出声时显示它，但只有应用名 / 窗口标题，不能控制
- 天气第一次打开会弹一次「使用当前位置」的定位授权；拒绝后天气板块只显示错误提示，可以在系统设置 → 隐私与安全性 → 定位服务里重新打开
- 想显示当天提醒：第一次读提醒会弹「访问提醒事项」，允许后岛内只读当天未完成提醒；在岛内删除会同步删系统提醒事项。不授权时只显示日程
- 想用相机板块：第一次打开会弹「“灵动岛”想访问相机」，允许即可；权限记在灵动岛名下，拒绝后可在系统设置 → 隐私与安全性 → 相机里重新打开。不装 CamShot 也能用，app 里随包带了一份

## 安装

两种方式使用同一份 SwiftUI 程序，功能相同。插件版和独立版只装一个即可，bundle id 相同。

### 方式一：DeepSeek Harness 插件

一条命令装（GitHub 源，不经过 npm）：

```sh
dsh plugin --profile web add github:Daaaaavid-zhou/dsh-Mac-island
```

也可以克隆本仓库，在 DeepSeek Harness → Plugins → Add plugin 里选仓库根目录（含 `package.json`）。

装好之后**完全退出 DeepSeek Harness（Cmd+Q）再打开** —— 插件会把自带的 `DynamicIsland.app` 复制到 `~/Applications` 并启动。

### 方式二：独立 App（DMG）

从 [Releases](https://github.com/Daaaaavid-zhou/dsh-Mac-island/releases/latest) 下载 `DynamicIsland-0.5.96.dmg`，打开后把 `DynamicIsland` 拖进「应用程序」。

独立版不要求安装或运行 DeepSeek Harness。AI 任务面板保留：DSH 任务读本机 `~/.dsh` 会话缓存，装了 DSH 就能看到；ChatGPT 任务读本地 Codex 日志；其他已安装的 AI 客户端在面板里显示入口。

> 两种方式首次启动都会被 Gatekeeper 拦下（自签名证书，没有 Apple 开发者证书）：在「应用程序」里右键 App →「打开」，或到「系统设置 → 隐私与安全性」点「仍要打开」。之后可以正常双击启动。

插件带的三条宿主路由（同源，页面可直接用）：

```text
GET  /plugins/dsh-mac-island/status    安装 / 运行状态
POST /plugins/dsh-mac-island/start     启动（已在跑就返回已有 pid）
POST /plugins/dsh-mac-island/stop      退出
```

不想让它自动启动：设环境变量 `ISLAND_AUTOSTART=0`。

## 天气

天气面板只按当前位置取数据，不启动、也不读取系统「天气」App：

- 点天气图标时向 CoreLocation 申请一次「使用期间」定位，成功后反查区名（例如「江夏区」）；
- 请求 Open-Meteo 的 `/v1/forecast`，取当前温度/体感/湿度/风速/降水和未来 5 天的高低温、天气代码；
- 先走 `historical-forecast-api.open-meteo.com`，失败再试 `api.open-meteo.com`（大陆网络下后者源站经常超时）；
- 每 30 分钟刷新一次，切进天气板块时立即请求一次；接口不需要 key；
- 定位被拒绝或两个入口都失败时，直接显示错误提示，不再回退到系统天气。

右列显示「今天宜穿 …」（按今天最低温 + 温差 + 降水概率 + 风速推算）和体感/湿度/风速/降水。
城市只能是定位反查的区名，没有城市搜索；不想给定位就不显示天气。

## 日历与提醒权限

第一次点日历图标，面板里会出现「允许访问 / 去设置」。点它之后系统会弹「允许 "DynamicIsland" 访问日历?」和「访问提醒事项?」，日历选**允许完全访问**，提醒选**允许**。

弹窗没出现（TCC 状态卡在 notDetermined）时，复位后再试：

```sh
tccutil reset Calendar local.dsh.dynamicisland
tccutil reset Reminders local.dsh.dynamicisland
```

授权记在 app 的签名身份上。这个 app 用固定自签名证书签名，所以升级插件、换版本都不用重给权限；
只有手动 reset 过、或者装了别处构建的版本时才需要再允许一次。日历只在本地读，不会上传。

## 相机

顶部相机图标打开相机板块：左列是 CamShot 的实时取景，右侧是快门、最近照片和「相册 / CamShot / 设置」。照片存在 `~/Pictures/CamShot`，按日期分目录，按快门后缩略图和文件名立即更新。

- 取景框支持滚轮和触控板二指捏合缩放（1×–3×）；拖出的浮窗按取景帧宽高比缩放，画面保持等比填充；
- 随 app 在 `Contents/Resources/CamShot.app` 带一份 CamShot（MIT，约 0.5 MB）；本机 `/Applications` 或 `~/Applications` 里已经装了 CamShot 时优先用已安装的那份，也可以用 `CAMSHOT_APP` 指定别的构建；
- 取景只在相机板块打开时运行，切走或退出 app 会释放；app 被强杀留下的取景进程，下次启动会先收掉；
- 第一次打开会请求相机权限。取景进程虽然是 CamShot，但它是 app 内的 helper，TCC 把权限记在宿主灵动岛名下：弹窗和系统设置里显示的是灵动岛，不是 CamShot；
- 关掉板块或退出只结束 `com.local.camshot` 的取景进程，不会误杀你正常开着的 CamShot。

## 网易云怎么接

播放状态和歌词都是读网易云音乐自己的调试端口（CDP）——不是录屏、不是 Accessibility 抓界面。它必须以调试端口启动：

```sh
open -n -a /Applications/NeteaseMusic.app --args --remote-debugging-port=9222
```

没有播放源时，左列保持播放页的进度条和暂停按钮，封面位置显示横向圆形软件列表（网易云音乐固定第一，接着是本机已安装的其他音乐软件和最近用过的播放源），右栏显示「暂无歌词」；点软件图标打开或激活对应应用。岛会在打开面板时自动尝试带调试端口接管网易云，不再显示「接管网易云」按钮。

> 为什么不用系统 Now Playing：macOS 27 上 `MediaRemote` 对 ad-hoc 签名的第三方进程返回空字典（实测 QuickTime 正在播放时 `INFO_COUNT=0`），这条路走不通。QQ 音乐 / 酷狗音乐改用下一节的 `/usr/bin/swift` 助手绕开。

## 哔哩哔哩桌面端

B站 播放器的「播放/暂停」按钮和时间文本都在辅助功能树里：岛用 AXPress 控制暂停，不需要把 B站 切到前台；当前/总时长从按钮同一行读取。进度条只展示，不提供岛上拖动跳转：B站 没有可靠的原生 seek 通道，之前的做法要短暂把 B站 切到前台再点进度条，容易被打断；现在进度仅供查看，跳转请直接在 B站 里拖。

这套控制需要「辅助功能」权限；第一次在岛上暂停/播放 B站 时会弹系统授权。只显示 B站 不控制不需要这项权限。

![哔哩哔哩控制](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-bili.png)

## Apple Music 和 Spotify

两个应用都通过 AppleScript 读当前曲目和播放位置（`player state`、`name` / `artist` / `album` / `duration` / `player position`），再用 `playpause`、`next track`、`previous track`、`set player position` 控制，所以歌名、歌手、封面、进度条、上一首 / 下一首和拖动跳转都能用。Apple Music 的封面优先直接读 `Music.app` 当前曲目自带的原图（raw data），本地文件和流媒体都有；读不到才退回 iTunes Search，并且只接受歌名对得上的结果，避免同名 / 翻唱配错图。Spotify 直接用它返回的 artwork url。

第一次读取会弹 macOS「自动化」授权，允许后不再提示；拒绝后岛仍能在应用出声时显示它，但只有应用名 / 窗口标题，不能控制。

Apple Music / Spotify 没有可用的歌词接口，右侧显示「暂无歌词」；QQ 音乐 / 酷狗音乐的歌词见下一节。

![Apple Music 完整曲目](https://raw.githubusercontent.com/Daaaaavid-zhou/dsh-Mac-island/main/assets/island-apple-music.png)

## QQ 音乐和酷狗音乐

两个应用都通过 macOS 的 MediaRemote 读「正在播放」信息，再用一个 `/usr/bin/swift` 常驻助手进程转发给岛：歌名、歌手、专辑、时长、播放位置和封面都能拿到，`playpause` / `nexttrack` / `previoustrack` / `set elapsed` 也走同一个助手。助手脚本在首次使用时写到 `~/Library/Application Support/DynamicIsland/MediaRemoteHelper.swift`，约每 0.8 秒刷新一次，不需要额外安装。

- 为什么不用 app 内直接调：本 app 是 ad-hoc 签名进程，macOS 27 的 MediaRemote 对这种进程静默返回空；`/usr/bin/swift` 解释器是 Apple 签名，能正常读到，所以把查询和命令放进这个助手，再由 stdin/stdout 与岛通信。
- 歌词按网易云 → QQ 音乐 → 酷狗音乐的公开接口依次匹配；QQ 音乐用 smartbox 搜索 + 歌词接口，酷狗用 krcs 搜索 + lyrics 下载。匹配时先按歌名 + 歌手，找不到时允许仅歌名完全相等的兜底，避免翻唱 / 微醺版配错。
- 暂停状态用 MediaRemote 的 `IsPlaying` 判断（QQ 音乐暂停时仍会上报 `PlaybackRate=1`，只看 rate 会把暂停画成播放）；岛内进度在暂停时保留本地位置，不会因 QQ 把 `ElapsedTime` 归零而回跳。
- 控制栏的暂停 / 播放、上一首 / 下一首、进度条拖动、歌词行点击都可用；暂停后封面和歌词会保留。


## 排错

| 现象 | 处理 |
|---|---|
| 媒体板块一直是软件图标列表和「暂无歌词」 | 所有专用媒体播放器都退出了（暂停不算退出，暂停会保留最后一帧；浏览器不算专用播放器），或网易云没用 9222 端口启动，见上一节 |
| 歌词一直「匹配歌词…」 | 歌名带现场版/翻唱后缀时匹配会失败；点下一首换一首，或在 README 提 issue 带上歌名 |
| 播放没有声音 | 先看 macOS 系统输出音量是不是 0（岛和网易云都改不了系统音量）；进度和歌词还在走，就说明音频流仍在输出 |
| 日历一直要授权 | `tccutil reset Calendar local.dsh.dynamicisland` 后重启 app |
| 日历只有日程、没有提醒 | 提醒权限没给：到「隐私与安全性 → 提醒事项」给 DynamicIsland 打开，或 `tccutil reset Reminders local.dsh.dynamicisland` 后重启 app |
| 音波颜色是默认蓝 | 封面还没下载完，或封面接近灰白（主色饱和度 < 0.12 时退回默认色） |
| 天气显示「请检查定位权限…」 | Open-Meteo 没取到数据；到「隐私与安全性 → 定位服务」里给 DynamicIsland 打开定位，或稍后重试 |
| 天气城市不对 | 只显示定位反查的区名，没有城市搜索；需要换城市请在系统定位服务里确认当前位置 |
| 拖文件没弹 AirDrop | 先确认「系统设置 → 通用 → 隔空投送」里接收是「仅联系人/所有人」；拖到岛上要真的悬停住再松手 |

## 它是怎么工作的

```text
插件 index.js ──open -n ~/Applications/DynamicIsland.app──▶ 原生 SwiftUI 面板（LSUIElement，不占 Dock）
                                                    │
网易云音乐 :9222 (CDP) ──Runtime.evaluate──▶ 歌名/歌手/封面/进度/播放态
Apple Music / Spotify ──AppleScript──▶ 曲目/封面/进度/播放控制
QQ 音乐 / 酷狗音乐 ──MediaRemote + /usr/bin/swift 助手──▶ 曲目/封面/进度/播放态/控制
网易云 / QQ / 酷狗 公开歌词接口 ───────────────▶ LRC
所有出声源 ──CoreAudio + MediaRemote──▶ 谁在出声用谁；同时出声按最后开始排序
EventKit ────────────────────────▶ 今日日程与提醒
Open-Meteo + CoreLocation ───────▶ 当前天气与 5 天预报
IOKit.ps ──────────────────────────▶ 电源接入与电量
NSSharingService(.sendViaAirDrop) ▶ 隔空投送
```

独立 DMG 里是同一份 `DynamicIsland.app`，不经过 `index.js`；双击启动即可。

- `vendor/DynamicIsland.app`：约 4.0 MB 的 SwiftUI 面板，用固定的自签名证书 `DynamicIsland Dev` 签名（固定身份，日历授权才不会因重新构建而失效），首次使用时复制到 `~/Applications`（固定路径，授权随路径走）。
- 启动必须走 `open`：直接 spawn 可执行文件时 TCC 会把进程算成宿主的子进程，日历授权永远拿不到、连弹窗都不出现。
- 面板本身是一个 `NSPanel`（`nonactivatingPanel` + 高于状态栏的 window level），所以不会抢焦点、也不占 Dock 和 Cmd-Tab。

## 已知取舍

- 网易云 / QQ 音乐 / 酷狗音乐 提供完整曲目、封面、歌词、进度与控制；Apple Music / Spotify 提供完整曲目、封面、进度与控制，但没有歌词；哔哩哔哩提供进度展示与暂停/播放，没有歌词、不支持岛上拖动跳转；酷我等其他播放器只有应用图标和窗口标题，不能控制（原因见上）。
- 多个源同时出声时，岛按「最后开始播放」选择；手动点过播放源时，手动选择优先，直到该源暂停或退出。
- 天气只走定位 + Open-Meteo，不打开也不读取系统「天气」；定位被拒绝或接口失败时直接显示错误。没有城市搜索，只能取当前位置。
- 没有音源时，左列保持播放页的进度条和暂停按钮（置灰），封面位置是横向圆形软件图标列表：网易云音乐固定第一，接着是本机已安装的其他音乐软件和最近用过的播放源；点图标打开或激活对应应用，右栏显示「暂无歌词」。
- 岛窗口比可见岛体大一圈（左右 10pt、顶部 60pt 透明外延），这些透明区域不接收鼠标，避免挡住下方窗口的标题栏。
- 源码里带默认关闭的固定大窗口 + 单进度 PoC 开关 `ISLAND_FIXED_PANEL=1`；不设置时仍走逐帧窗口缩放路径，不影响正常使用。
- 发布用的是自签名证书而非 Apple 开发者证书，首次打开需要右键「打开」绕过 Gatekeeper；签名身份固定，所以日历授权能一直沿用。

## 开发

`vendor/DynamicIsland.app` 由本仓库 `app/` 里的 SwiftUI 源码构建（同一份源码，没有额外依赖）：

```sh
cd app
./scripts/build-app.sh          # swift build → build/DynamicIsland.app
./scripts/build-dmg.sh          # 发布用 DMG → ../backups/dmg/DynamicIsland-<version>.dmg
```

只要 Command Line Tools 就够，不需要装 Xcode；代价是项目里不能用 `@State`/`@Binding` 宏（CLT 不带 SwiftUI 宏插件），状态统一用 `ObservableObject`，动画用 `TimelineView` 驱动。

### 备份留存

- DMG 备份放在 `backups/dmg/`，`build-dmg.sh` 生成新版本后自动按版本号保留最新 5 个，删除更早的。
- npm 包备份放在 `backups/npm/`，根目录执行 `npm pack` 后由 `postpack` 自动移入并在超过 5 个时删除最早的版本。

改完代码后把新构建复制回去：

```sh
./scripts/setup-signing.sh        # 只需一次：建固定自签名证书 DynamicIsland Dev
cd app && ./scripts/build-app.sh  # 已自动用该证书签名
cd .. && rm -rf vendor/DynamicIsland.app && ditto app/build/DynamicIsland.app vendor/DynamicIsland.app
codesign --verify --strict vendor/DynamicIsland.app && npm pack  # 自动归档到 backups/npm/，保留最新 5 个
```

用固定证书而不是 ad-hoc 的意义：TCC 的 designated requirement 绑定在这里，重新构建不会让日历授权失效。

## 发布前检查

每次上线前先对齐辅设计的改动，再构建和发版。不能只挑本次 bug 相关的文件同步，从下一版开始按下面的顺序执行。

1. 在主仓库拉最新 `main`，确认工作区干净，跑 `scripts/drift-check.sh`，并记下上次发布 tag。
2. 看 `git log --oneline <上次发布tag>..HEAD`，把所有 `[辅设计]` 提交涉及的源码文件同步到发布仓库的 `app/Sources`。辅设计的已提交改动默认全部带上。
3. 用 `diff -rq Sources/DynamicIsland ../island-harness/app/Sources/DynamicIsland` 逐项核对。每一条差异都要能解释：已同步，或明确暂缓。
4. 暂缓的改动不能静默漏掉：写进本次 Release 说明和「已知取舍」，并注明原因和计划版本。
5. 更新 README 的功能列表、版本号和 DMG 链接，确认辅设计改动的用户可见部分已经写进去；再改 `Info.plist`、`package.json` 和 `market/`，构建 DMG、发 Release。

> 0.5.80 的教训：发布仓库和主仓库当时有 6 个文件差异，只同步了本次修复相关的 3 个，另外 3 个辅设计的相机/胶囊改动没有说明就留下了。以后要么整批对齐，要么在 README 里明确记为暂缓。

> 0.5.82 同步了 0.5.81 之后的 5 个文件（岛窗口鼠标穿透、无刘海圆角、设置拖动），没有暂缓项。

> 0.5.86 整批同步了 0.5.83–0.5.86 的 8 个文件（单条展开时间轴、动画节奏、展开预热与防降频、收起态文字裁切修复），没有暂缓项。

> 0.5.87 同步了 0.5.86 之后的 7 个文件（新增 IslandFlags.swift、固定大窗口 PoC 默认关闭、胶囊水平中心固定、去掉胶囊内容层缩放/旋转），没有暂缓项。

> 0.5.94 同步了 0.5.87 之后的 17 个文件（设置页导航胶囊实时拖拽、歌词精确匹配与无播放源空态、空态横向最近图标与已安装音乐软件列表、播放源移除剪映、电量配色规则、充电上限提醒图标绿色），没有暂缓项。

> 0.5.96 同步了 0.5.94 之后的 11 个源文件（新增 IslandScaleCanvas.swift、IslandWindowController+MediaKeys.swift；不同 MacBook 屏幕尺寸等比缩放；展开态空格 / ⌘← / ⌘→ 媒体快捷键），没有暂缓项。

## License

MIT
