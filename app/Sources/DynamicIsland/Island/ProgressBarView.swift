import AppKit
import SwiftUI

/// 歌曲进度条：点击任意位置直接跳、按住拖动实时预览、松手才真正 seek。
/// 用 NSView 而不是 SwiftUI 手势：这台机器只有 CLT，没有 SwiftUI 宏（@State 编译不过），
/// 顺便还能把 3pt 的条撑成 14pt 的点击区域，并自己画 CALayer 预览。
struct ProgressBar: NSViewRepresentable {
    let progress: Double
    /// B站 等外部视频只展示进度，不让拖：没有可靠的原生 seek 通道，点击还会把 B站 切到前台。
    var interactive = true
    var onSeek: (Double) -> Void

    func makeNSView(context: Context) -> ProgressBarNSView {
        let view = ProgressBarNSView()
        view.onCommit = onSeek
        view.interactive = interactive
        return view
    }

    func updateNSView(_ view: ProgressBarNSView, context: Context) {
        view.onCommit = onSeek
        view.interactive = interactive
        view.progress = progress
    }
}

final class ProgressBarNSView: NSView {
    var progress: Double = 0 {
        didSet {
            guard preview == nil else { return }
            layoutBar()
        }
    }
    var onCommit: ((Double) -> Void)?
    var interactive = true {
        didSet { window?.invalidateCursorRects(for: self) }
    }

    private let track = CALayer()
    private let fill = CALayer()
    private var preview: Double?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        track.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.15).cgColor
        track.cornerRadius = 1.5
        fill.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.85).cgColor
        fill.cornerRadius = 1.5
        layer?.addSublayer(track)
        layer?.addSublayer(fill)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        layoutBar()
    }

    override func resetCursorRects() {
        guard interactive else { return }
        addCursorRect(bounds, cursor: .pointingHand)
    }

    private func layoutBar() {
        let height: CGFloat = 3
        let y = (bounds.height - height) / 2
        let ratio = preview ?? min(max(progress, 0), 1)
        // 进度很小时，圆角会把填充整个吃掉；至少留 2pt 可见，并按实际宽度收圆角。
        let rawWidth = bounds.width * ratio
        let fillWidth = min(bounds.width, max(min(2, bounds.width), rawWidth))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = CGRect(x: 0, y: y, width: bounds.width, height: height)
        fill.frame = CGRect(x: 0, y: y, width: fillWidth, height: height)
        fill.cornerRadius = min(1.5, fillWidth / 2)
        CATransaction.commit()
    }

    private func ratio(at point: NSPoint) -> Double {
        guard bounds.width > 0 else { return 0 }
        return min(max(Double(point.x / bounds.width), 0), 1)
    }

    override func mouseDown(with event: NSEvent) {
        guard interactive else { return }
        preview = ratio(at: convert(event.locationInWindow, from: nil))
        layoutBar()
    }

    override func mouseDragged(with event: NSEvent) {
        guard preview != nil else { return }
        preview = ratio(at: convert(event.locationInWindow, from: nil))
        layoutBar()
    }

    override func mouseUp(with event: NSEvent) {
        guard preview != nil else { return }
        let target = ratio(at: convert(event.locationInWindow, from: nil))
        preview = nil
        layoutBar()
        onCommit?(target)
    }
}
