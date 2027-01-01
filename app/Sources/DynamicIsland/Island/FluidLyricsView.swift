import AppKit
import CoreText
import QuartzCore
import SwiftUI

/// 展开态歌词列表。
///
/// 滚动和逐行高亮都交给 Core Animation 层完成。媒体时钟仍按原有频率推送进度，
/// 但只要当前行没变，这里不会再重建文字层、重算布局或打断正在进行的滚动。
struct FluidLyricsRepresentable: NSViewRepresentable {
    let lines: [LyricLine]
    let currentIndex: Int
    let appearance: IslandAppearanceSnapshot
    let onSeek: (Double) -> Void

    func makeNSView(context: Context) -> FluidLyricsView {
        let view = FluidLyricsView()
        view.onSeek = onSeek
        return view
    }

    func updateNSView(_ view: FluidLyricsView, context: Context) {
        view.onSeek = onSeek
        view.apply(lines: lines, currentIndex: currentIndex, appearance: appearance)
    }
}

/// 每个可见/可点击的歌词行都是独立的 CATextLayer；整块文字放在同一个内容层上，
/// 换行时只移动内容层的 position.y，不触发 SwiftUI 的逐行隐式动画或布局重排。
final class FluidLyricsView: NSView {
    var onSeek: ((Double) -> Void)?

    private let viewportLayer = CALayer()
    private let fadeMask = CAGradientLayer()
    private let contentLayer = CALayer()
    private var lineLayers: [CATextLayer] = []

    private var lines: [LyricLine] = []
    private var currentIndex = -1
    private var snapshot = IslandAppearanceSnapshot.standard
    private var lineFrames: [CGRect] = []

    private var contentHeight: CGFloat = 1
    private var measuredWidth: CGFloat = -1
    private var measuredHeight: CGFloat = -1
    private var measuredScale: CGFloat = 0
    private var hasPositioned = false

    private let verticalInset: CGFloat = 60
    private let lineSpacing: CGFloat = 9
    private let focusAnchor: CGFloat = 0.43
    private let scrollDuration: CFTimeInterval = 0.38

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        viewportLayer.backgroundColor = NSColor.clear.cgColor
        viewportLayer.masksToBounds = true
        viewportLayer.anchorPoint = .zero
        layer?.addSublayer(viewportLayer)

        // 顶部和底部渐隐，保持原先 SwiftUI mask 的视觉范围。
        fadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.white.cgColor,
            NSColor.white.cgColor,
            NSColor.clear.cgColor,
        ]
        fadeMask.locations = [0, 0.24, 0.76, 1]
        fadeMask.startPoint = CGPoint(x: 0.5, y: 1)
        fadeMask.endPoint = CGPoint(x: 0.5, y: 0)
        viewportLayer.mask = fadeMask

        contentLayer.anchorPoint = .zero
        contentLayer.backgroundColor = NSColor.clear.cgColor
        viewportLayer.addSublayer(contentLayer)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        guard width > 1, height > 1 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        viewportLayer.frame = bounds
        fadeMask.frame = viewportLayer.bounds
        CATransaction.commit()

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let sizeChanged = abs(width - measuredWidth) > 0.5
            || abs(height - measuredHeight) > 0.5
            || scale != measuredScale
        guard !lines.isEmpty else { return }
        if sizeChanged {
            hasPositioned = false
            rebuildLayers(width: width, scale: scale, animateToCurrent: false)
        }
    }

    func apply(lines newLines: [LyricLine], currentIndex newIndex: Int, appearance newAppearance: IslandAppearanceSnapshot) {
        let linesChanged = newLines != lines
        let appearanceChanged = newAppearance != snapshot
        let indexChanged = newIndex != currentIndex
        guard linesChanged || appearanceChanged || indexChanged else { return }

        lines = newLines
        currentIndex = newIndex
        snapshot = newAppearance

        let width = bounds.width
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard width > 1, bounds.height > 1 else {
            measuredWidth = -1
            return
        }

        if linesChanged || appearanceChanged {
            // 新歌或字体变化时直接对齐当前行，不把旧歌的滚动位置带过来。
            hasPositioned = false
            rebuildLayers(width: width, scale: scale, animateToCurrent: false)
        } else if indexChanged {
            // 仅当前行改变：重建字体样式，再用一条独立的 CA 动画平滑滚动。
            rebuildLayers(width: width, scale: scale, animateToCurrent: hasPositioned)
        }
    }

    private func rebuildLayers(width: CGFloat, scale: CGFloat, animateToCurrent: Bool) {
        guard width > 0 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let previousPositionY = contentLayer.presentation()?.position.y ?? contentLayer.position.y
        let wasPositioned = hasPositioned

        lineLayers.forEach { $0.removeFromSuperlayer() }
        lineLayers.removeAll(keepingCapacity: true)
        lineFrames.removeAll(keepingCapacity: true)

        let layout = makeLineLayouts(width: width)
        contentHeight = max(1, layout.totalHeight)
        contentLayer.bounds = CGRect(x: 0, y: 0, width: width, height: contentHeight)

        for item in layout.items {
            let textLayer = CATextLayer()
            textLayer.anchorPoint = .zero
            textLayer.bounds = CGRect(x: 0, y: 0, width: width, height: item.height)
            textLayer.position = CGPoint(x: 0, y: contentHeight - item.top - item.height)
            textLayer.string = item.attributed
            textLayer.isWrapped = true
            textLayer.alignmentMode = .center
            textLayer.truncationMode = .none
            // 字体下伸部会略微超出字形名义高度；放大到边界外描画，避免下沿被切掉。
            textLayer.masksToBounds = false
            textLayer.contentsScale = scale
            textLayer.allowsEdgeAntialiasing = true
            contentLayer.addSublayer(textLayer)
            lineLayers.append(textLayer)
            lineFrames.append(textLayer.frame)
        }

        measuredWidth = width
        measuredHeight = bounds.height
        measuredScale = scale
        viewportLayer.speed = 1
        fadeMask.frame = viewportLayer.bounds
        let target = targetOffset()
        let targetY = finalPositionY(for: target)

        if animateToCurrent, wasPositioned, hasPositioned, !LiquidGlassAccessibility.reduceMotion {
            // 动画中的 presentation layer 才是用户此刻看到的画面；从它起步，
            // 即使上一句滚动尚未结束也不会跳回目标位置。
            contentLayer.position = CGPoint(x: 0, y: targetY)
        } else {
            contentLayer.removeAnimation(forKey: "lyricScroll")
            contentLayer.position = CGPoint(x: 0, y: targetY)
            hasPositioned = true
        }
        CATransaction.commit()

        guard animateToCurrent, wasPositioned, hasPositioned,
              !LiquidGlassAccessibility.reduceMotion,
              abs(targetY - previousPositionY) > 0.25 else { return }
        let animation = CABasicAnimation(keyPath: "position.y")
        animation.fromValue = previousPositionY
        animation.toValue = targetY
        animation.duration = scrollDuration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.61, 0.36, 1)
        animation.isRemovedOnCompletion = true
        contentLayer.add(animation, forKey: "lyricScroll")
    }

    private struct LayoutItem {
        let attributed: NSAttributedString
        let top: CGFloat
        let height: CGFloat
    }

    private func makeLineLayouts(width: CGFloat) -> (items: [LayoutItem], totalHeight: CGFloat) {
        var items: [LayoutItem] = []
        items.reserveCapacity(lines.count)
        var top = verticalInset
        // 给实际排版留出 1pt 余量，避免不同字体的小数宽度让最后半个字被裁掉。
        let textWidth = max(1, width - 1)

        for (index, line) in lines.enumerated() {
            let active = index == currentIndex
            let font = snapshot.nsFont(
                size: active ? 14.5 : 12,
                weight: active ? .semibold : .regular
            )
            let color = NSColor.white.withAlphaComponent(active ? 1 : 0.3)
            let wrapped = Self.wrapLyric(
                line.text,
                font: font,
                color: color,
                width: textWidth,
                lineSpacing: active ? 2 : 1
            )
            items.append(LayoutItem(attributed: wrapped.attributed, top: top, height: wrapped.height))
            top += wrapped.height + lineSpacing
        }

        return (items, max(1, top - lineSpacing + verticalInset))
    }

    /// 把一句歌词预先拆成适合当前字体、字号和列宽的实际排版行。
    ///
    /// CATextLayer 对富文本的自动换行并不可靠，而且直接设置 `isWrapped`
    /// 在长中文行上仍会画出边界。因此这里用 Core Text 按真实字形宽度断行，
    /// 再把换行写进富文本；CATextLayer 只负责绘制已经确定的每一行。
    private static func wrapLyric(
        _ rawText: String,
        font: NSFont,
        color: NSColor,
        width: CGFloat,
        lineSpacing: CGFloat
    ) -> (attributed: NSAttributedString, height: CGFloat) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = lineSpacing
        let source = rawText.isEmpty ? " " : rawText
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]

        let single = NSAttributedString(string: source, attributes: attributes)
        let natural = Self.visualLineRanges(for: single, width: width)

        // 只有一行时不用动；需要换行时优先把各行长度分得均匀一些，
        // 避免第一行塞满而末行只剩一两个字。
        var chosen = natural
        if natural.count > 1 {
            let singleLine = CTLineCreateWithAttributedString(single)
            let totalWidth = CGFloat(CTLineGetTypographicBounds(singleLine, nil, nil, nil))
            var balancedWidth = ceil(totalWidth / CGFloat(natural.count))
            while balancedWidth < width {
                let attempt = Self.visualLineRanges(for: single, width: max(1, balancedWidth))
                if attempt.count <= natural.count {
                    chosen = attempt
                    break
                }
                balancedWidth += 0.5
            }
        }

        let sourceNSString = source as NSString
        var displayLines: [String] = []
        displayLines.reserveCapacity(chosen.count)
        for range in chosen {
            let piece = sourceNSString.substring(with: range)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                displayLines.append(piece)
            }
        }
        if displayLines.isEmpty { displayLines = [" "] }

        let rendered = NSAttributedString(
            string: displayLines.joined(separator: "\n"),
            attributes: attributes
        )
        let measured = rendered.boundingRect(
            with: CGSize(width: width + 2, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        // Core Text 的排版高度还包含行间 leading 与字体下伸部，CATextLayer
        // 的实际绘制基线又可能因字体不同而下移。按实际行数预留完整行高，
        // 再给上下各留 3pt 描画余量，避免任何字号下句尾笔画被图层裁掉。
        let nominalHeight = lineHeight * CGFloat(displayLines.count)
            + lineSpacing * CGFloat(max(0, displayLines.count - 1))
        let height = max(lineHeight, ceil(max(measured.height, nominalHeight)) + 6)
        return (rendered, max(1, height))
    }

    /// 返回每一条实际排版行在原字符串中的 UTF-16 范围。
    private static func visualLineRanges(
        for attributed: NSAttributedString,
        width: CGFloat
    ) -> [NSRange] {
        let length = attributed.length
        guard length > 0 else { return [] }
        let typesetter = CTTypesetterCreateWithAttributedString(attributed as CFAttributedString)
        var start = 0
        var ranges: [NSRange] = []
        while start < length {
            var count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            if count <= 0 {
                count = max(1, (attributed.string as NSString).rangeOfComposedCharacterSequence(at: start).length)
            }
            count = min(count, length - start)
            ranges.append(NSRange(location: start, length: count))
            start += count
        }
        return ranges
    }

    private func targetOffset(for index: Int? = nil) -> CGFloat {
        guard !lineFrames.isEmpty, bounds.height > 1 else { return 0 }
        let clamped = min(max(0, index ?? currentIndex), lineFrames.count - 1)
        let frame = lineFrames[clamped]
        let itemTop = contentHeight - frame.maxY
        let desired = itemTop - focusAnchor * (bounds.height - frame.height)
        let maxOffset = max(0, contentHeight - bounds.height)
        return min(max(0, desired), maxOffset)
    }

    private func finalPositionY(for offset: CGFloat) -> CGFloat {
        // offset 是从内容顶部量下来的滚动距离；子层坐标却以内容底部为 0。
        // 对锚点在左下角的内容层来说，顶部滚动 offset 对应的左下角位置为：
        // bounds.height - contentHeight + offset。
        bounds.height - contentHeight + offset
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), !lineFrames.isEmpty else { return }
        let visibleContentY = contentLayer.presentation()?.position.y ?? contentLayer.position.y
        // 文字层坐标自下而上；换算到点击位置在内容层里的纵坐标再找出所在行。
        let localY = point.y - visibleContentY
        for (index, frame) in lineFrames.enumerated() where localY >= frame.minY - lineSpacing / 2 && localY <= frame.maxY + lineSpacing / 2 {
            guard lines.indices.contains(index) else { return }
            onSeek?(lines[index].time)
            return
        }
    }
}
