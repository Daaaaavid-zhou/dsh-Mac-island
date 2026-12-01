import SwiftUI

/// 展开态顶部导航：左三（媒体、日历、天气），右二（隔空投送、DSH 任务）。
/// 整条放在刘海高度带里，正好落在两侧"耳朵"上，不额外占用内容高度。
struct IslandNavBar: View {
    @Binding var section: IslandSection
    /// 播放源选择器开合状态（切走分区时收起）。
    @Binding var pickerOpen: Bool
    /// 刘海宽度：中间这块是屏幕物理开孔，任何内容画在那里都会被硬件挡住。
    var notchWidth: CGFloat = 208
    /// 封面主色：只给选中项的胶囊底上一层很淡的颜色。
    var accent: Color = Color(red: 0.44, green: 0.68, blue: 0.97)
    var onAirdrop: () -> Void

    /// 左右两条"耳朵"的可视宽度，导航只允许落在这里面。
    private var earWidth: CGFloat {
        max(0, (IslandMetrics.expandedWidth - notchWidth) / 2)
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                tab(.media, icon: "play.rectangle.fill", help: "媒体播放")
                tab(.calendar, icon: "calendar", help: "日历日程")
                tab(.weather, icon: "sun.max.fill", help: "天气")
            }
            .frame(width: earWidth)

            // 刘海正下方留空，不摆任何控件
            Color.clear.frame(width: notchWidth)

            HStack(spacing: 5) {
                NavIconButton(icon: "dot.radiowaves.left.and.right", help: "隔空投送") {
                    onAirdrop()
                }
                tab(.tasks, icon: "chart.bar.xaxis", help: "DSH 任务进度")
            }
            .frame(width: earWidth)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tab(_ value: IslandSection, icon: String, help: String) -> some View {
        NavIconButton(icon: icon, help: help, selected: section == value, accent: accent) {
            DebugLog.line("tab click -> \(value.rawValue)")
            section = value
            pickerOpen = false
            if value == .weather { WeatherService.shared.start() }
            if value == .calendar { CalendarService.shared.start() }
            if value == .tasks { HarnessService.shared.start() }
        }
    }
}

/// 导航图标按钮：选中时白图标 + 浅底胶囊，未选中弱化成半透明。
struct NavIconButton: View {
    let icon: String
    let help: String
    var selected = false
    var enabled = true
    var accent: Color = Color(red: 0.44, green: 0.68, blue: 0.97)
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(iconOpacity))
                .frame(width: 28, height: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? accent.opacity(0.14) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    private var iconOpacity: Double {
        if !enabled { return 0.3 }
        return selected ? 1.0 : 0.45
    }
}
