import SwiftUI

/// 墨滴开关：改写自 UI Moments（MIT，© 2026 guanmo-ai，https://github.com/guanmo-ai/ui-moments）
/// 的 gallery/originals/index.html（#ink-switch）。
/// 保留 84×46 比例；开启时蓝色液态从左端跟着滑钮铺到右端，颜色换成调用处传入的产品色。
/// 外层用 `.frame` 缩到设置行里，内部按比例缩放。
struct InkSwitch: View {
    var isOn: Bool
    var accent: Color
    var surface: Color
    var ink: Color
    /// 关闭最后一个通知来源时直接切到静止态，不播放铺色或滑钮回弹。
    var animated: Bool = true

    private var reduceMotion: Bool {
        !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let inset = height * (5.0 / 46.0)
            let knob = height - inset * 2
            let travel = max(0, width - knob - inset * 2)

            ZStack {
                Capsule(style: .continuous)
                    .fill(ink.opacity(0.13))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.black.opacity(0.09), lineWidth: 0.5)
                    )

                InkFlood(
                    isOn: isOn,
                    color: accent,
                    reduceMotion: reduceMotion
                )

                Circle()
                    .fill(surface)
                    .frame(width: knob, height: knob)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.09), lineWidth: 0.5))
                    .shadow(color: Color.black.opacity(0.12), radius: knob * 0.18, x: 0, y: knob * 0.08)
                    .offset(x: (isOn ? travel : 0) - (width - knob) / 2 + inset)
                    .animation(knobSpring, value: isOn)
            }
            .frame(width: width, height: height)
            .clipShape(Capsule(style: .continuous))
        }
    }

    private var knobSpring: Animation {
        reduceMotion ? .linear(duration: 0) : .timingCurve(0.3, 1.45, 0.5, 1, duration: 0.52)
    }
}

/// 开启时主色液态贴着轨道左端一路铺到右端；关闭时直接收掉，不从右端收拢。
private struct InkFlood: View {
    var isOn: Bool
    var color: Color
    var reduceMotion: Bool

    var body: some View {
        GeometryReader { proxy in
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: isOn ? proxy.size.width : 0, height: proxy.size.height)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                .animation(flood, value: isOn)
        }
        .allowsHitTesting(false)
    }

    private var flood: Animation {
        if reduceMotion || !isOn { return .linear(duration: 0) }
        // 与滑钮同一曲线和时长，液态跟着滑钮从左往右铺开。
        return .timingCurve(0.3, 1.45, 0.5, 1, duration: 0.52)
    }
}
