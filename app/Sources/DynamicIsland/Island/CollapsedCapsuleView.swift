import AppKit
import QuartzCore
import SwiftUI

/// 岛下胶囊共用的圆角轮廓（歌词、链接和解锁胶囊）：用自定义三次曲线，
/// 圆角比 SwiftUI 的 Capsule 略方一些。30pt 高时留空的旧规则为底角 26、顶角 4；
/// 直接给 Capsule 设 26 半径会被 SwiftUI 按高度 clamp 回 15，看起来和原来一样。
struct CapsuleCornerShape: InsettableShape {
    var insetAmount: CGFloat = 0
    /// nil 时沿用旧规则：底角取岛体同一 26，顶角吃掉剩余高度。
    var topRadius: CGFloat?
    var bottomRadius: CGFloat?

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let x0 = r.minX
        let y0 = r.minY
        let x1 = r.maxX
        let y1 = r.maxY
        let h = max(0, r.height)
        let br = min(bottomRadius ?? IslandMetrics.collapsedCorner, h)
        let tr = min(topRadius ?? max(0, h - br), h)
        let bc = br * 0.78
        let tc = tr * 0.78

        var p = Path()
        p.move(to: CGPoint(x: x0 + tr, y: y0))
        p.addLine(to: CGPoint(x: x1 - tr, y: y0))
        if tr > 0 {
            p.addCurve(
                to: CGPoint(x: x1, y: y0 + tr),
                control1: CGPoint(x: x1 - tr + tc, y: y0),
                control2: CGPoint(x: x1, y: y0 + tr - tc)
            )
        }
        p.addLine(to: CGPoint(x: x1, y: y1 - br))
        if br > 0 {
            p.addCurve(
                to: CGPoint(x: x1 - br, y: y1),
                control1: CGPoint(x: x1, y: y1 - br + bc),
                control2: CGPoint(x: x1 - br + bc, y: y1)
            )
            p.addLine(to: CGPoint(x: x0 + br, y: y1))
            p.addCurve(
                to: CGPoint(x: x0, y: y1 - br),
                control1: CGPoint(x: x0 + br - bc, y: y1),
                control2: CGPoint(x: x0, y: y1 - br + bc)
            )
        } else {
            p.addLine(to: CGPoint(x: x0, y: y1))
        }
        p.addLine(to: CGPoint(x: x0, y: y0 + tr))
        if tr > 0 {
            p.addCurve(
                to: CGPoint(x: x0 + tr, y: y0),
                control1: CGPoint(x: x0, y: y0 + tr - tc),
                control2: CGPoint(x: x0 + tr - tc, y: y0)
            )
        }
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> CapsuleCornerShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

/// 收起态岛下方独立的歌词 / 链接胶囊：同一尺寸、同一位置，链接优先。
struct CollapsedCapsuleView: View {
    @ObservedObject var model: CapsuleModel
    @Environment(\.islandAppearance) private var appearance
    /// nil 时保留「底 26、顶 4」的旧形状；对比 / 新方案显式传上下圆角。
    var topRadius: CGFloat? = nil
    var bottomRadius: CGFloat? = nil

    private var shape: CapsuleCornerShape {
        CapsuleCornerShape(topRadius: topRadius, bottomRadius: bottomRadius)
    }

    var body: some View {
        ZStack {
            // 歌词 / 链接胶囊始终是纯黑：它是岛下的延伸，不参与液态玻璃换肤。
            Color.black
            switch model.content {
            case .hidden:
                EmptyView()
            case .lyric(let text):
                lyricRow(text)
            case .link(let url):
                linkRow(url)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 0.8)
        }
        // 换行必须即时替换；这里做 crossfade 会让旧行和新行同时出现、叠字。
        .preferredColorScheme(.dark)
    }

    private func lyricRow(_ text: String) -> some View {
        GeometryReader { geo in
            let available = geo.size.width
            let iconWidth: CGFloat = 12
            let spacing: CGFloat = 7
            let textWidth = MarqueeText.measure(text, size: 14, weight: .semibold, appearance: appearance)
            let fits = iconWidth + spacing + textWidth <= available - 2

            HStack(spacing: spacing) {
                Image(systemName: "music.note")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.42))
                if fits {
                    Text(text)
                        .islandFont(size: 14, weight: .semibold)
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    MarqueeText(
                        text: text,
                        font: appearance.nsFont(size: 14, weight: .semibold),
                        color: NSColor.white.withAlphaComponent(0.92)
                    )
                    .frame(width: max(0, available - iconWidth - spacing), height: geo.size.height)
                }
            }
            .frame(width: available, height: geo.size.height, alignment: fits ? .center : .leading)
        }
        .padding(.horizontal, 16)
    }

    private func linkRow(_ url: URL) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "link")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
            Text(displayHost(url))
                .islandFont(size: 11.5, weight: .semibold)
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text("打开")
                .islandFont(size: 10.5, weight: .medium)
                .foregroundStyle(.white.opacity(0.5))
            Image(systemName: "arrow.up.right")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .help("点击打开 \(url.absoluteString)")
    }

    private func displayHost(_ url: URL) -> String {
        var text = url.host ?? url.absoluteString
        if text.hasPrefix("www.") { text.removeFirst(4) }
        let path = url.path
        if !path.isEmpty, path != "/" { text += path }
        return text
    }
}

/// 单行文本：短句交给 SwiftUI 居中；放不下时保持字号，用 CATextLayer 向左循环滚动。
private struct MarqueeText: NSViewRepresentable {
    var text: String
    var font: NSFont
    var color: NSColor

    static func measure(
        _ text: String,
        size: CGFloat,
        weight: NSFont.Weight,
        appearance: IslandAppearanceSnapshot
    ) -> CGFloat {
        let font = appearance.nsFont(size: size, weight: weight)
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    func makeNSView(context: Context) -> MarqueeTextView {
        let view = MarqueeTextView()
        view.apply(text: text, font: font, color: color)
        return view
    }

    func updateNSView(_ view: MarqueeTextView, context: Context) {
        view.apply(text: text, font: font, color: color)
    }
}

private final class MarqueeTextView: NSView {
    private let textLayer = CATextLayer()
    private var text = ""
    private var font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private var textColor = NSColor.white
    private var measuredWidth: CGFloat = 1
    private var lastContainerWidth: CGFloat = -1
    private var lastMeasuredWidth: CGFloat = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor
        textLayer.anchorPoint = CGPoint(x: 0, y: 0.5)
        textLayer.alignmentMode = .left
        textLayer.isWrapped = false
        textLayer.truncationMode = .none
        textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        layer?.addSublayer(textLayer)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        textLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    func apply(text: String, font: NSFont, color: NSColor) {
        let changed = text != self.text
            || font != self.font
            || color != self.textColor
        self.text = text
        self.font = font
        self.textColor = color
        guard changed else { return }

        let attributed = NSAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: color]
        )
        textLayer.string = attributed
        textLayer.font = font
        textLayer.fontSize = font.pointSize
        textLayer.foregroundColor = color.cgColor
        measuredWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let containerWidth = bounds.width
        let containerHeight = bounds.height
        guard containerWidth > 0, containerHeight > 0 else { return }

        let sizeChanged = abs(lastContainerWidth - containerWidth) > 0.5
            || abs(lastMeasuredWidth - measuredWidth) > 0.5
        guard sizeChanged else { return }

        let lineHeight = ceil(font.pointSize * 1.35)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let reduceMotion = LiquidGlassAccessibility.reduceMotion
        textLayer.truncationMode = reduceMotion ? .end : .none
        textLayer.bounds = CGRect(
            x: 0, y: 0,
            width: max(1, reduceMotion ? containerWidth : measuredWidth),
            height: lineHeight
        )
        textLayer.position = CGPoint(x: 0, y: containerHeight / 2)
        CATransaction.commit()
        textLayer.removeAnimation(forKey: "marquee")

        let overflow = measuredWidth - containerWidth
        if overflow > 0.5 && !reduceMotion {
            let speed: CGFloat = 32
            let hold: CFTimeInterval = 1.0
            let scroll = CFTimeInterval(overflow / speed)
            let total = hold + scroll + hold
            let animation = CAKeyframeAnimation(keyPath: "position.x")
            animation.values = [
                NSNumber(value: 0),
                NSNumber(value: 0),
                NSNumber(value: -overflow),
                NSNumber(value: -overflow),
            ]
            animation.keyTimes = [
                NSNumber(value: 0),
                NSNumber(value: hold / total),
                NSNumber(value: (hold + scroll) / total),
                NSNumber(value: 1),
            ]
            animation.duration = total
            animation.repeatCount = .infinity
            animation.timingFunctions = [
                CAMediaTimingFunction(name: .linear),
                CAMediaTimingFunction(name: .linear),
                CAMediaTimingFunction(name: .linear),
            ]
            animation.isRemovedOnCompletion = false
            textLayer.add(animation, forKey: "marquee")
        }
        lastContainerWidth = containerWidth
        lastMeasuredWidth = measuredWidth
    }
}
