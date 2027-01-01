import AppKit

/// 没有真实播放时，用 ISLAND_DEMO=1 启动可以看到完整的展开态。
enum Demo {
    static let enabled = ProcessInfo.processInfo.environment["ISLAND_DEMO"] == "1"

    static func track() -> NowPlaying {
        var np = NowPlaying()
        np.title = "起风了"
        np.artist = "买辣椒也用券"
        np.album = "起风了"
        np.duration = 326
        np.elapsed = 74
        np.rate = 1
        np.artwork = previewArtwork
        return np
    }

    /// 演示曲目用的暖色落日封面：只给 ISLAND_DEMO 与设置页预览。
    static let previewArtwork: NSImage = {
        let side: CGFloat = 256
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        defer { image.unlockFocus() }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return image }

        let space = CGColorSpaceCreateDeviceRGB()
        let colors = [
            CGColor(red: 0.48, green: 0.17, blue: 0.39, alpha: 1),
            CGColor(red: 0.93, green: 0.33, blue: 0.30, alpha: 1),
            CGColor(red: 0.98, green: 0.63, blue: 0.30, alpha: 1)
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.52, 1]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: side),
                end: CGPoint(x: side, y: 0),
                options: []
            )
        }

        // 右上方的暖色光晕与斜向细光线，缩小成封面后仍有层次。
        ctx.setFillColor(red: 1, green: 0.84, blue: 0.46, alpha: 0.30)
        ctx.fillEllipse(in: CGRect(x: 120, y: 110, width: 130, height: 130))
        ctx.setFillColor(red: 0.34, green: 0.12, blue: 0.32, alpha: 0.28)
        ctx.fillEllipse(in: CGRect(x: -42, y: -24, width: 164, height: 150))
        ctx.setStrokeColor(red: 1, green: 0.91, blue: 0.76, alpha: 0.32)
        ctx.setLineWidth(2)
        ctx.move(to: CGPoint(x: 26, y: 168))
        ctx.addCurve(
            to: CGPoint(x: 230, y: 68),
            control1: CGPoint(x: 86, y: 222),
            control2: CGPoint(x: 170, y: 140)
        )
        ctx.strokePath()
        return image
    }()

    static let lrc = """
[00:00.00]起风了 - 买辣椒也用券
[00:12.30]这一路上走走停停
[00:16.80]顺着少年漂流的痕迹
[00:21.20]迈出车站的前一刻
[00:25.40]竟有些犹豫
[00:29.90]不禁笑这近乡情怯
[00:33.90]仍无可避免
[00:37.20]而长野的天
[00:39.80]依旧那么暖
[00:42.30]风吹起了从前
[00:46.60]从前初识这世间
[00:49.60]万般流连
[00:51.40]看着天边似在眼前
[00:54.50]也甘愿赴汤蹈火去走它一遍
[01:00.20]如今走过这世间
[01:03.10]万般流连
[01:04.90]翻过岁月不同侧脸
[01:08.00]措不及防闯入你的笑颜
[01:14.00]我曾难自拔于世界之大
[01:18.00]也沉溺于其中梦话
[01:21.30]不得真假 不做挣扎 不惧笑话
[01:26.80]我曾将青春翻涌成她
[01:30.40]也曾指尖弹出盛夏
[01:33.70]心之所动 就随缘去吧
[01:39.20]逆着光行走 任风吹雨打
"""
}
