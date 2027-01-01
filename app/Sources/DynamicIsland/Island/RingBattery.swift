//
//  RingBattery.swift
//  灵动岛环形电量指示器（Deployment target: iOS 17.0+）
//
//  用法（Live Activity / Dynamic Island）：
//
//  DynamicIsland {
//      DynamicIslandExpandedRegion(.center) {
//          RingBattery(value: context.state.battery, size: .expanded, charging: context.state.isCharging)
//      }
//  } compactLeading: {
//      RingBattery(value: context.state.battery, size: .compact, charging: context.state.isCharging)
//  } compactTrailing: {
//      EmptyView()
//  } minimal: {
//      RingBattery(value: context.state.battery, size: .compact)
//  }
//
//  注意：动态岛内的进度用 .trim(from:to:) 实现，
//  它等价于 SVG 的 stroke-dasharray + stroke-dashoffset（trim 按路径比例裁切，天然可动画）。
//

import SwiftUI

// MARK: - 尺寸档位

public enum RingBatterySize {
    case compact    // 22pt 紧凑态：只显示充电图标
    case regular    // 34pt 常规态：数字
    case expanded   // 52pt 展开态：数字 + %

    var pointSize: CGFloat {
        switch self {
        case .compact: return 22
        case .regular: return 34
        case .expanded: return 52
        }
    }

    var showsDigits: Bool { self != .compact }
    var showsPercentSign: Bool { self == .expanded }
}

// MARK: - 主视图

/// 用 ObservableObject 保存动画进度，避开 Command Line Tools 缺少 SwiftUI 宏插件的问题。
final class RingBatteryAnimator: ObservableObject {
    @Published var progress: Double = 0
    @Published var sweepProgress: Double = 0
    var sweepGeneration = 0
    var didSweep = false
    var didAppear = false
}

public struct RingBattery: View {
    /// 电量 0...100，越界自动 clamp
    public var value: Double
    public var size: RingBatterySize
    public var charging: Bool
    /// 系统低电量模式；只有这个状态用黄色。
    public var lowPowerMode: Bool
    /// 是否显示数字；默认跟随 size。
    public var showsDigits: Bool
    /// 是否已充满。中心不再画勾，充满时只显示 100%。
    public var full: Bool
    /// 首次出现时是否从 0 扫到当前值（2s）。放在会反复重建的容器里建议关掉
    public var animateOnAppear: Bool

    @StateObject private var animator = RingBatteryAnimator()

    public init(
        value: Double,
        size: RingBatterySize = .expanded,
        charging: Bool = false,
        lowPowerMode: Bool = false,
        animateOnAppear: Bool = true,
        showsDigits: Bool? = nil,
        full: Bool = false
    ) {
        self.value = value
        self.size = size
        self.charging = charging
        self.lowPowerMode = lowPowerMode
        self.animateOnAppear = animateOnAppear
        self.showsDigits = showsDigits ?? size.showsDigits
        self.full = full
    }

    public var body: some View {
        let side = size.pointSize

        ZStack {
            ring(side)
            center(side)
        }
        .frame(width: side, height: side)
        .task {
            await entryAnimation()
            beginSweep()
        }
        .onChange(of: clamped) { _, newValue in
            transition(to: newValue)
        }
        .onChange(of: charging) { _, isCharging in
            if isCharging {
                animator.didSweep = false
                beginSweep()
            } else {
                animator.didSweep = false
                animator.sweepGeneration += 1
                animator.sweepProgress = 0
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(charging ? "电量（充电中）" : "电量")
        .accessibilityValue("\(Int(clamped.rounded()))%")
    }

    // MARK: 圆环

    @ViewBuilder
    private func ring(_ side: CGFloat) -> some View {
        // 设计稿坐标系 120×120：r=46，stroke=17（约 r 的 37%），四周留 5.5 安全边
        let stroke = side * 17 / 120
        let inset = side * 14 / 120
        let cap = StrokeStyle(lineWidth: stroke, lineCap: .round)

        ZStack {
            // 轨道：butt 端点，整圈首尾相接时不会叠出凸点
            Circle()
                .stroke(Color.white.opacity(0.16),
                        style: StrokeStyle(lineWidth: stroke, lineCap: .butt))
                .padding(inset)

            // 充电时彩色进度弧从起点长到当前电量；120° 的圆头就是移动中的彩色条。
            let sweep = sweepArcProgress

            // 充电光晕（静态，灵动岛里无限循环动画不可靠）
            if charging {
                Circle()
                    .trim(from: 0, to: sweep)
                    .stroke(gradient, style: cap)
                    .padding(inset)
                    .rotationEffect(.degrees(-90))
                    .blur(radius: side * 4 / 120)
                    .opacity(0.32)
            }

            // 进度环：trim 0→1 即 dasharray 全部可见，与 offset 递减等价
            Circle()
                .trim(from: 0, to: sweep)
                .stroke(gradient, style: cap)
                .padding(inset)
                .rotationEffect(.degrees(-90))
        }
    }

    // MARK: 中心内容

    @ViewBuilder
    private func center(_ side: CGFloat) -> some View {
        if showsDigits {
            HStack(alignment: .firstTextBaseline, spacing: side * 0.010) {
                CountingNumber(value: animator.progress * 100, side: side)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: side * 0.145, weight: .semibold))
                        .foregroundStyle(Color(white: 0.64))
                } else if size.showsPercentSign {
                    Text("%")
                        .islandFont(size: side * 0.098, weight: .medium)
                        .foregroundStyle(.white.opacity(0.5))
                        .minimumScaleFactor(0.7)
                }
            }
            // 字号放大后仍要给数字留出圆环内径：固定外框只压缩文字，
            // 不让「100%」或「100 + 闪电」压到环线上。
            .frame(width: side * 0.58)
            // 尾部挂着 % 或闪电时，整组重心右偏，把组合回拨半个字形宽，
            // 让数字本身落在圆环正中心（数字才是视觉锚点）
            .offset(x: (size.showsPercentSign || charging) ? side * 0.022 : 0)
        } else if charging {
            Image(systemName: "bolt.fill")
                .font(.system(size: side * 0.4, weight: .semibold))
                .foregroundStyle(Color(white: 0.64))
        }
    }

    // MARK: 视觉

    private var gradient: LinearGradient {
        LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 充满（或 100%）绿；20% 及以下红（包括低电量模式）；低电量模式黄；其余绿。
    private var palette: [Color] {
        if full || clamped >= 100 {
            return [Color(red: 0.20, green: 0.84, blue: 0.29),
                    Color(red: 0.19, green: 0.82, blue: 0.35)]
        }
        if clamped <= 20 {
            return [Color(red: 1.00, green: 0.27, blue: 0.23),
                    Color(red: 1.00, green: 0.23, blue: 0.19)]
        }
        if lowPowerMode {
            return [Color(red: 1.00, green: 0.84, blue: 0.04),
                    Color(red: 1.00, green: 0.69, blue: 0.00)]
        }
        return [Color(red: 0.20, green: 0.84, blue: 0.29),
                Color(red: 0.19, green: 0.82, blue: 0.35)]
    }

    private var clamped: Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 100)
    }

    /// 100% 时收一点点，避免两个圆头端点重合鼓包
    private var drawnProgress: Double {
        min(animator.progress, 0.999)
    }

    /// 充电时把彩色进度弧按 sweepProgress 从 0 拉到当前电量。
    /// sweepProgress 存的是弧长比例（0...target），不是 0...1，所以这里先归一化。
    private var sweepArcProgress: Double {
        guard charging, size.pointSize >= 52, animator.didSweep else { return drawnProgress }
        let target = max(drawnProgress, 0.0001)
        let fraction = min(1, max(0, animator.sweepProgress / target))
        return min(drawnProgress * fraction, 0.999)
    }

    // MARK: 动画

    private func entryAnimation() async {
        guard !animator.didAppear else { return }
        animator.didAppear = true

        let target = clamped / 100
        guard animateOnAppear, !LiquidGlassAccessibility.loopsSuppressed else {
            animator.progress = target
            return
        }

        // 让首帧以 0 渲染出去，再开启补间
        try? await Task.sleep(nanoseconds: 16_000_000)
        withAnimation(.easeOut(duration: 2.0)) {
            animator.progress = target
        }
    }

    private func transition(to percent: Double) {
        guard animator.didAppear else { return }
        let target = percent / 100

        withAnimation(LiquidGlassAccessibility.loopsSuppressed ? nil : .easeOut(duration: 0.6)) {
            animator.progress = target
        }
    }

    /// 充电画面出现时，让彩色进度弧从起点长到当前电量；只在大环上做。
    private func beginSweep() {
        guard charging, size.pointSize >= 52, !animator.didSweep,
              !LiquidGlassAccessibility.loopsSuppressed else { return }
        animator.didSweep = true
        animator.sweepGeneration += 1
        let generation = animator.sweepGeneration
        animator.sweepProgress = 0
        let target = min(clamped / 100, 0.999)
        // 用逐帧推进而不是 withAnimation：这个视图可能先在收起态的窗口里构建，
        // SwiftUI 事务会在窗口展开前就把终值提交掉，看不到条子移动。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: IslandMotion.chargeSweepDelayNanoseconds)
            guard charging, generation == animator.sweepGeneration else { return }
            guard !LiquidGlassAccessibility.loopsSuppressed else {
                animator.sweepProgress = target
                return
            }
            let started = Date()
            let duration = IslandMotion.chargeSweepDuration
            while generation == animator.sweepGeneration {
                // 运行中切入省电或减弱动态效果：立即落到完整电量，不再继续定时重绘。
                if LiquidGlassAccessibility.loopsSuppressed {
                    animator.sweepProgress = target
                    break
                }
                let elapsed = Date().timeIntervalSince(started)
                let raw = min(1, max(0, elapsed / duration))
                let eased = 1 - pow(1 - raw, 3)
                animator.sweepProgress = target * eased
                if raw >= 1 { break }
                try? await Task.sleep(nanoseconds: IslandMotion.chargeSweepFrameNanoseconds)
            }
        }
    }
}

// MARK: - 数字滚动

/// 服从 animatableData 的文字：圆环用同一个 progress 驱动，数字不会瞬跳
private struct CountingNumber: View, Animatable {
    var value: Double
    var side: CGFloat

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text("\(Int(value.rounded()))")
            // 等宽数字：滚动时字宽恒定，数字不会左右跳。
            .islandFont(size: side * 0.22, weight: .semibold, monospacedDigit: true)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}
