## 新增插件

- 插件名：`dsh-Mac-island`
- 仓库：https://github.com/Daaaaavid-zhou/dsh-Mac-island
- npm：https://www.npmjs.com/package/dsh-mac-island
- 分类建议：`tools`（桌面系统集成：启动并管理一个原生 macOS 应用）

## 做什么

mac 的灵动岛：贴在刘海上的常驻胶囊，悬停展开成播放控制 + 滚动歌词面板，点日历图标左侧换成月历、右侧显示当天日程，把文件拖上去松手即系统隔空投送，顶部相机图标可调起 CamShot 取景和快门；收起态播放时岛下方还会浮出一条独立歌词胶囊。插件包自带 `vendor/DynamicIsland.app`（约 5 MB，SwiftUI，固定自签名 `DynamicIsland Dev`），首次加载时复制到 `~/Applications` 并用 LaunchServices 启动（直接 spawn 会让 TCC 把进程算成宿主子进程，日历授权永远拿不到）。另提供独立 DMG（`DynamicIsland-0.5.80.dmg`），不依赖 DeepSeek Harness 即可安装；AI 任务面板保留。

## 自检

- [x] `dsh.bundle.patch` 指向 `cordis.patch.yml`，包含 `- insert: id: dsh-mac-island`
- [x] 仓库根目录即 npm 包目录，`npm pack` 产物含 `index.js` / `cordis.patch.yml` / `vendor/DynamicIsland.app`
- [x] 宿主路由：`GET /plugins/dsh-mac-island/status`、`POST /start`、`POST /stop`
- [x] 本机实测：`npm pack` 后把 vendor 里的 .app 复制到新路径、`open -n` 能正常起进程（pid 出现在 pgrep，退出干净）
- [x] 仓库已加 topic `dsh-plugin`
- [x] icon 为 GitHub 托管的 png（`assets/icon-180.png`）

## 备注

- 仅支持 macOS 14+ / Apple Silicon（`os: ["darwin"]`、`cpu: ["arm64"]`）
- 网易云歌词依赖它以 `--remote-debugging-port=9222` 启动；QQ 音乐 / 酷狗音乐 走 MediaRemote + `/usr/bin/swift` 助手（自签名进程直接调 MediaRemote 会返回空）
- 默认加载即启动灵动岛，`ISLAND_AUTOSTART=0` 可关闭
