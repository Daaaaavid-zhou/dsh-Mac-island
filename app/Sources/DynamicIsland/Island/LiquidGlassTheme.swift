import AppKit
import SwiftUI

/// 液态玻璃岛的配色。前七款从菜单栏所在的纯黑开始，向下化开成同一种色调的薄雾；
/// 最后一项「随媒体」在液态玻璃的所有板块和通知中改用封面提取的协调多色，其余时候回落月白。
enum IslandGlassTint: String, CaseIterable, Identifiable {
    case moonWhite
    case mistBlue
    case jade
    case pine
    case dusk
    case rose
    case amber
    case mediaArtwork

    var id: String { rawValue }

    var title: String {
        switch self {
        case .moonWhite: return "月白"
        case .mistBlue: return "雾蓝"
        case .jade: return "青岚"
        case .pine: return "松雾"
        case .dusk: return "暮紫"
        case .rose: return "绯霞"
        case .amber: return "琥珀"
        case .mediaArtwork: return "随媒体"
        }
    }

    /// 色卡上的短名保持单行；辅助功能读完整名称。
    var accessibilityTitle: String {
        self == .mediaArtwork ? "随媒体取色" : title
    }

    var recipe: GlassTintRecipe {
        switch self {
        case .mistBlue:
            return .init(
                deep: Color(.sRGB, red: 0.030, green: 0.070, blue: 0.145),
                body: Color(.sRGB, red: 0.095, green: 0.215, blue: 0.415),
                glow: Color(.sRGB, red: 0.335, green: 0.555, blue: 0.865),
                light: Color(.sRGB, red: 0.715, green: 0.845, blue: 1.000)
            )
        case .moonWhite, .mediaArtwork:
            return .init(
                deep: Color(.sRGB, red: 0.070, green: 0.082, blue: 0.105),
                body: Color(.sRGB, red: 0.270, green: 0.305, blue: 0.350),
                glow: Color(.sRGB, red: 0.690, green: 0.735, blue: 0.790),
                light: Color(.sRGB, red: 0.960, green: 0.975, blue: 1.000)
            )
        case .jade:
            return .init(
                deep: Color(.sRGB, red: 0.022, green: 0.105, blue: 0.125),
                body: Color(.sRGB, red: 0.060, green: 0.265, blue: 0.305),
                glow: Color(.sRGB, red: 0.255, green: 0.655, blue: 0.700),
                light: Color(.sRGB, red: 0.655, green: 0.900, blue: 0.915)
            )
        case .pine:
            return .init(
                deep: Color(.sRGB, red: 0.032, green: 0.105, blue: 0.078),
                body: Color(.sRGB, red: 0.085, green: 0.270, blue: 0.205),
                glow: Color(.sRGB, red: 0.330, green: 0.675, blue: 0.535),
                light: Color(.sRGB, red: 0.700, green: 0.915, blue: 0.820)
            )
        case .dusk:
            return .init(
                deep: Color(.sRGB, red: 0.085, green: 0.052, blue: 0.170),
                body: Color(.sRGB, red: 0.225, green: 0.145, blue: 0.390),
                glow: Color(.sRGB, red: 0.565, green: 0.455, blue: 0.855),
                light: Color(.sRGB, red: 0.825, green: 0.755, blue: 1.000)
            )
        case .rose:
            return .init(
                deep: Color(.sRGB, red: 0.145, green: 0.052, blue: 0.100),
                body: Color(.sRGB, red: 0.340, green: 0.130, blue: 0.235),
                glow: Color(.sRGB, red: 0.775, green: 0.435, blue: 0.590),
                light: Color(.sRGB, red: 1.000, green: 0.815, blue: 0.875)
            )
        case .amber:
            return .init(
                deep: Color(.sRGB, red: 0.140, green: 0.075, blue: 0.025),
                body: Color(.sRGB, red: 0.330, green: 0.190, blue: 0.070),
                glow: Color(.sRGB, red: 0.790, green: 0.535, blue: 0.270),
                light: Color(.sRGB, red: 1.000, green: 0.855, blue: 0.635)
            )
        }
    }
}

struct GlassTintRecipe: Equatable {
    let deep: Color
    let body: Color
    let glow: Color
    let light: Color
    /// 从真实封面提取的协调色相，只用于彩色雾团；固定色卡保持为空。
    var companions: [Color] = []

    var isMulticolor: Bool { !companions.isEmpty }

    /// 把整套玻璃色从纯黑按进度混回目标色。切换主题时由背景自己逐帧插值颜色，
    /// 不改变内容层透明度。
    func revealed(_ progress: Double) -> GlassTintRecipe {
        let k = min(1, max(0, progress))
        func mix(_ color: Color) -> Color {
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return color }
            return Color(
                .sRGB,
                red: Double(rgb.redComponent) * k,
                green: Double(rgb.greenComponent) * k,
                blue: Double(rgb.blueComponent) * k
            )
        }
        return GlassTintRecipe(
            deep: mix(deep),
            body: mix(body),
            glow: mix(glow),
            light: mix(light),
            companions: companions.map(mix)
        )
    }
}

/// 液态玻璃接通电源时的专属色：墨绿→翡翠→嫩芽的青绿电流感，不跟随手动色卡，
/// 黄/红只用于低电量模式和 20% 以下的警示，与环形电量的颜色语义一致。
enum ChargingGlassStyle {
    static func recipe(for color: ChargingColor) -> GlassTintRecipe {
        switch color {
        case .green:
            return .init(
                deep: Color(.sRGB, red: 0.012, green: 0.070, blue: 0.058),
                body: Color(.sRGB, red: 0.032, green: 0.255, blue: 0.195),
                glow: Color(.sRGB, red: 0.180, green: 0.820, blue: 0.600),
                light: Color(.sRGB, red: 0.720, green: 1.000, blue: 0.850),
                companions: [
                    Color(.sRGB, red: 0.075, green: 0.650, blue: 0.590),
                    Color(.sRGB, red: 0.360, green: 0.925, blue: 0.610),
                    Color(.sRGB, red: 0.790, green: 0.940, blue: 0.410),
                ]
            )
        case .yellow:
            return .init(
                deep: Color(.sRGB, red: 0.090, green: 0.060, blue: 0.018),
                body: Color(.sRGB, red: 0.290, green: 0.195, blue: 0.040),
                glow: Color(.sRGB, red: 0.980, green: 0.710, blue: 0.220),
                light: Color(.sRGB, red: 1.000, green: 0.900, blue: 0.600),
                companions: [
                    Color(.sRGB, red: 0.960, green: 0.620, blue: 0.180),
                    Color(.sRGB, red: 1.000, green: 0.820, blue: 0.320),
                    Color(.sRGB, red: 0.820, green: 0.840, blue: 0.340),
                ]
            )
        case .red:
            return .init(
                deep: Color(.sRGB, red: 0.110, green: 0.028, blue: 0.048),
                body: Color(.sRGB, red: 0.320, green: 0.070, blue: 0.115),
                glow: Color(.sRGB, red: 0.980, green: 0.340, blue: 0.380),
                light: Color(.sRGB, red: 1.000, green: 0.800, blue: 0.780),
                companions: [
                    Color(.sRGB, red: 0.960, green: 0.290, blue: 0.430),
                    Color(.sRGB, red: 0.990, green: 0.460, blue: 0.370),
                    Color(.sRGB, red: 1.000, green: 0.590, blue: 0.610),
                ]
            )
        }
    }
}

enum LiquidGlassAccessibility {
    static var reduceTransparency: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    static var reduceMotion: Bool {
        if ProcessInfo.processInfo.environment["ISLAND_REDUCE_MOTION_DEMO"] == "1" { return true }
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// 自动循环的装饰（音波、任务流光、扫弧）在省电模式下也停住。
    /// 状态本身仍由静态图标、数字和进度比例表达。
    @MainActor
    static var loopsSuppressed: Bool {
        reduceMotion || PowerService.shared.isLowPowerMode
    }
}

/// 默认 UI 与液态玻璃之间只插值背景颜色：底部纯黑始终保留，
/// 毛玻璃、雾团与高光都不改变整层透明度，文字、尺寸和轮廓不参与动画。
enum IslandUIStyleTransition {
    static let duration: TimeInterval = 0.62

    static var animation: Animation? {
        LiquidGlassAccessibility.reduceMotion ? nil : .easeInOut(duration: duration)
    }
}

/// 透明窗口里的毛玻璃层。关闭透明度时调用方不会创建它，而是使用不透明深色底。
struct GlassMaterialView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
    }
}

/// 液态玻璃底：顶部 `topInset` 保持纯黑，向下由黑过渡到所选色系的薄雾。
/// 固定色卡只用同一色系的深、中、亮三阶；随媒体取色时再叠加封面提取的协调色雾团。
/// 关闭动态时固定光位，降低透明度时去掉毛玻璃并改为不透明渐变。
struct LiquidGlassBackdrop: View, Animatable {
    var tint: IslandGlassTint = .moonWhite
    /// 充电或媒体封面实时生成的配色；非空时覆盖所选色卡。
    var recipe: GlassTintRecipe? = nil
    var topInset: CGFloat = 0
    /// 0 为纯黑背景，1 为完整玻璃色。数值由 SwiftUI 在切换主题时插值。
    var reveal: Double = 1
    var animated: Bool = false
    /// 充电动画比静态主题的雾光走得更明显；普通主题保持原来的缓慢节奏。
    var flowTempo: Double = 1
    var frameRate: Double = 24

    var animatableData: Double {
        get { reveal }
        set { reveal = newValue }
    }

    private var colors: GlassTintRecipe { (recipe ?? tint.recipe).revealed(reveal) }
    private var visibility: Double { min(1, max(0, reveal)) }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let still = !animated || LiquidGlassAccessibility.reduceMotion
            let solid = LiquidGlassAccessibility.reduceTransparency
            let top = normalizedTop(height: size.height)

            ZStack {
                if solid {
                    opaqueBase(top: top)
                } else {
                    if reveal > 0.001 {
                        GlassMaterialView()
                    }
                    Color(.sRGB, red: 0.018, green: 0.024, blue: 0.048).opacity(0.20)
                    materialBase(top: top)
                }

                if still {
                    mist(size: size, time: 0, top: top, solid: solid, moving: false)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / max(12, frameRate), paused: false)) { context in
                        mist(
                            size: size,
                            time: context.date.timeIntervalSinceReferenceDate * flowTempo,
                            top: top,
                            solid: solid,
                            moving: true
                        )
                    }
                }

                // 下半区一层极淡的斜向反光，让颜色像雾一样有玻璃的通透感。
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0), location: 0),
                        .init(color: .white.opacity((top > 0 ? 0.065 : 0.10) * visibility), location: top > 0 ? top + (1 - top) * 0.34 : 0.12),
                        .init(color: .white.opacity(0.015 * reveal), location: 0.72),
                        .init(color: .white.opacity(0), location: 1),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if topInset > 0 {
                    topBlackFade(top: top)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .allowsHitTesting(false)
    }

    private func normalizedTop(height: CGFloat) -> CGFloat {
        guard topInset > 0 else { return 0 }
        return min(1, max(0, topInset / max(1, height)))
    }

    private func opaqueBase(top: CGFloat) -> some View {
        let stops: [Gradient.Stop]
        if top >= 0.995 {
            stops = [.init(color: .black, location: 0), .init(color: .black, location: 1)]
        } else if top > 0 {
            let lower = 1 - top
            stops = [
                .init(color: .black, location: 0),
                .init(color: .black, location: top),
                .init(color: colors.deep, location: min(1, top + lower * 0.09)),
                .init(color: colors.body, location: min(1, top + lower * 0.62)),
                .init(color: colors.body, location: 1),
            ]
        } else {
            stops = [
                .init(color: colors.deep, location: 0),
                .init(color: colors.body, location: 0.58),
                .init(color: colors.body, location: 1),
            ]
        }
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }

    private func materialBase(top: CGFloat) -> some View {
        let stops: [Gradient.Stop]
        if top >= 0.995 {
            stops = [.init(color: .black, location: 0), .init(color: .black, location: 1)]
        } else if top > 0 {
            let lower = 1 - top
            stops = [
                .init(color: .black, location: 0),
                .init(color: .black, location: top),
                .init(color: colors.deep.opacity(0.90), location: min(1, top + lower * 0.10)),
                .init(color: colors.body.opacity(0.86), location: min(1, top + lower * 0.62)),
                .init(color: colors.glow.opacity(0.42), location: 1),
            ]
        } else {
            stops = [
                .init(color: colors.deep.opacity(0.93), location: 0),
                .init(color: colors.body.opacity(0.88), location: 0.56),
                .init(color: colors.glow.opacity(0.38), location: 1),
            ]
        }
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }

    /// 半透明纯黑盖住顶部；从菜单栏底边开始缓慢化开。
    private func topBlackFade(top: CGFloat) -> some View {
        let lower = 1 - top
        let stops: [Gradient.Stop] = top >= 0.995
            ? [.init(color: .black, location: 0), .init(color: .black, location: 1)]
            : [
                .init(color: .black, location: 0),
                .init(color: .black, location: top),
                .init(color: .black.opacity(0.86), location: top + lower * 0.10),
                .init(color: .black.opacity(0.60), location: top + lower * 0.21),
                .init(color: .black.opacity(0.30), location: top + lower * 0.34),
                .init(color: .black.opacity(0.08), location: top + lower * 0.47),
                .init(color: .black.opacity(0), location: top + lower * 0.60),
                .init(color: .black.opacity(0), location: 1),
            ]
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }

    /// 同色系的雾团。静止时是稳定的薄雾；流动时亮雾、暗色与封面协和色沿不同轨道
    /// 互相穿过并融合，大小和浓度也随相位缓慢起伏，只让颜色本身互动。
    @ViewBuilder
    private func mist(size: CGSize, time t: TimeInterval, top: CGFloat, solid: Bool, moving: Bool) -> some View {
        let w = max(1, size.width)
        let h = max(1, size.height)
        let boost: Double = solid ? 0.90 : 1.0
        let floor = top > 0 ? top + (1 - top) * 0.26 : 0.08
        let primaryStrength: Double = colors.isMulticolor ? 0.64 : 1.0
        let motion: Double = moving ? 1 : 0
        let hueAngle = t * 0.38

        ZStack {
            Ellipse()
                .fill(colors.glow.opacity((0.40 + 0.10 * motion * sin(t * 0.42 + 0.3)) * boost * primaryStrength))
                .frame(
                    width: w * (0.88 + 0.10 * motion * cos(t * 0.36)),
                    height: h * (1.08 + 0.08 * motion * sin(t * 0.31 + 1.2))
                )
                .position(
                    x: w * (0.30 + 0.24 * motion * sin(t * 0.36)),
                    y: h * (0.76 + 0.09 * motion * cos(t * 0.31))
                )
                .blur(radius: h * 0.29)

            Ellipse()
                .fill(colors.deep.opacity((0.54 + 0.10 * motion * cos(t * 0.29 + 0.8)) * boost))
                .frame(
                    width: w * (0.68 + 0.09 * motion * sin(t * 0.33 + 0.5)),
                    height: h * (0.94 + 0.07 * motion * cos(t * 0.27))
                )
                .position(
                    x: w * (0.52 + 0.30 * motion * cos(t * 0.30 + 0.4)),
                    y: h * (0.80 + 0.10 * motion * sin(t * 0.34 + 0.6))
                )
                .blur(radius: h * 0.27)

            Ellipse()
                .fill(colors.glow.opacity((0.24 + 0.10 * motion * sin(t * 0.38 + 1.6)) * boost * primaryStrength))
                .frame(
                    width: w * (0.62 + 0.10 * motion * sin(t * 0.34 + 2.0)),
                    height: h * (0.78 + 0.09 * motion * cos(t * 0.29 + 0.4))
                )
                .position(
                    x: w * (0.68 + 0.24 * motion * sin(t * 0.33 + 2.1)),
                    y: h * (max(floor, 0.60) + 0.12 * motion * cos(t * 0.29 + 1.1))
                )
                .blur(radius: h * 0.27)

            Ellipse()
                .fill(colors.light.opacity((0.17 + 0.10 * motion * cos(t * 0.37 + 0.2)) * boost * primaryStrength))
                .frame(
                    width: w * (0.38 + 0.08 * motion * sin(t * 0.35 + 0.9)),
                    height: h * (0.58 + 0.08 * motion * cos(t * 0.32 + 1.7))
                )
                .position(
                    x: w * (0.48 + 0.30 * motion * cos(t * 0.28 + 1.1)),
                    y: h * (max(floor, 0.69) + 0.15 * motion * sin(t * 0.30 + 0.6))
                )
                .blur(radius: h * 0.25)

            // 封面带来的协和色相绕同一片中心旋转：彼此穿过、叠在一起时自然混色，
            // 同时各自改变大小与浓度，交汇处形成新的过渡色，而不是几条独立的色带。
            if colors.companions.count > 0 {
                let angle = hueAngle
                Ellipse()
                    .fill(colors.companions[0].opacity((0.38 + 0.12 * motion * sin(angle + 0.4)) * boost))
                    .frame(
                        width: w * (0.62 + 0.08 * motion * cos(angle * 0.83)),
                        height: h * (0.90 + 0.08 * motion * sin(angle * 0.71 + 0.5))
                    )
                    .position(
                        x: w * (0.36 + 0.26 * motion * cos(angle)),
                        y: h * (max(floor, 0.76) + 0.12 * motion * sin(angle))
                    )
                    .blur(radius: h * 0.25)
            }
            if colors.companions.count > 1 {
                let angle = hueAngle + 2.094
                Ellipse()
                    .fill(colors.companions[1].opacity((0.33 + 0.11 * motion * cos(angle + 0.7)) * boost))
                    .frame(
                        width: w * (0.56 + 0.09 * motion * sin(angle * 0.77 + 0.2)),
                        height: h * (0.80 + 0.09 * motion * cos(angle * 0.69 + 1.1))
                    )
                    .position(
                        x: w * (0.51 + 0.29 * motion * cos(angle)),
                        y: h * (max(floor, 0.79) + 0.12 * motion * sin(angle))
                    )
                    .blur(radius: h * 0.26)
            }
            if colors.companions.count > 2 {
                let angle = hueAngle + 4.189
                Ellipse()
                    .fill(colors.companions[2].opacity((0.35 + 0.11 * motion * sin(angle + 1.3)) * boost))
                    .frame(
                        width: w * (0.50 + 0.08 * motion * cos(angle * 0.81 + 0.8)),
                        height: h * (0.76 + 0.08 * motion * sin(angle * 0.73 + 1.9))
                    )
                    .position(
                        x: w * (0.53 + 0.32 * motion * cos(angle)),
                        y: h * (max(floor, 0.78) + 0.13 * motion * sin(angle))
                    )
                    .blur(radius: h * 0.25)
            }
        }
    }
}

/// 液态玻璃的静态细描边。顶部 `topInset` 内隐藏，只在玻璃边缘保留很轻的高光；
/// 背景流动只发生在内部的色雾里，不在边缘跑动线条，也不扫描高光。
struct LiquidGlassRim<S: Shape>: View, Animatable {
    let shape: S
    var tint: IslandGlassTint = .mistBlue
    var recipe: GlassTintRecipe? = nil
    var topInset: CGFloat = 0
    var reveal: Double = 1

    var animatableData: Double {
        get { reveal }
        set { reveal = newValue }
    }

    private var colors: GlassTintRecipe { (recipe ?? tint.recipe).revealed(reveal) }
    private var visibility: Double { min(1, max(0, reveal)) }

    var body: some View {
        GeometryReader { proxy in
            let height = max(1, proxy.size.height)
            let top = topInset > 0 ? min(1, max(0, topInset / height)) : 0
            Group {
                if top >= 0.995 {
                    Color.clear
                } else {
                    strokes
                        .mask(revealMask(top: top))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .opacity(visibility)
        }
        .allowsHitTesting(false)
    }

    private var strokes: some View {
        let border = LinearGradient(
            stops: [
                .init(color: .white.opacity(0.82), location: 0),
                .init(color: colors.light.opacity(0.66), location: 0.13),
                .init(color: colors.glow.opacity(0.34), location: 0.34),
                .init(color: .white.opacity(0.13), location: 0.55),
                .init(color: colors.glow.opacity(0.38), location: 0.79),
                .init(color: colors.light.opacity(0.72), location: 1),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        return shape.stroke(border, lineWidth: 1.05)
    }

    @ViewBuilder
    private func revealMask(top: CGFloat) -> some View {
        if top <= 0 {
            Color.white
        } else {
            let lower = 1 - top
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0), location: 0),
                    .init(color: .white.opacity(0), location: top),
                    .init(color: .white.opacity(0.32), location: min(1, top + lower * 0.07)),
                    .init(color: .white.opacity(0.84), location: min(1, top + lower * 0.18)),
                    .init(color: .white.opacity(1), location: min(1, top + lower * 0.30)),
                    .init(color: .white.opacity(1), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}
