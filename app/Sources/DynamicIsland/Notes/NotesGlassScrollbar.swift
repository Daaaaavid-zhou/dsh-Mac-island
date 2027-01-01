import AppKit
import SwiftUI

struct NotesScrollSnapshot: Equatable {
    var contentHeight: CGFloat = 0
    var offset: CGFloat = 0
}

struct NotesScrollSnapshotKey: PreferenceKey {
    static var defaultValue = NotesScrollSnapshot()

    static func reduce(value: inout NotesScrollSnapshot, nextValue: () -> NotesScrollSnapshot) {
        value = nextValue()
    }
}

struct NotesViewportHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// 滚动指示条的纯数值状态；不保存任何笔记内容。
@MainActor
final class NotesScrollbarModel: ObservableObject {
    static let shared = NotesScrollbarModel()

    @Published private(set) var contentHeight: CGFloat = 0
    @Published private(set) var viewportHeight: CGFloat = 0
    @Published private(set) var offset: CGFloat = 0
    @Published private(set) var isDragging = false
    private weak var scrollView: NSScrollView?
    var dragStartProgress: CGFloat?

    private init() {}

    func updateSnapshot(_ snapshot: NotesScrollSnapshot) {
        if abs(snapshot.contentHeight - contentHeight) > 0.4 { contentHeight = snapshot.contentHeight }
        if !isDragging, abs(snapshot.offset - offset) > 0.4 { offset = snapshot.offset }
    }

    func updateViewport(_ height: CGFloat) {
        if abs(height - viewportHeight) > 0.4 { viewportHeight = height }
    }

    func attach(_ scrollView: NSScrollView) {
        self.scrollView = scrollView
    }

    func beginDragging() {
        isDragging = true
    }

    func endDragging() {
        isDragging = false
        dragStartProgress = nil
        guard let scrollView, let document = scrollView.documentView else { return }
        let origin = scrollView.contentView.bounds.origin.y
        let maximum = max(0, document.bounds.height - scrollView.contentView.bounds.height)
        offset = document.isFlipped ? origin : max(0, maximum - origin)
    }

    /// 将玻璃引条的进度映射到真正的 NSScrollView，滚动内容与滑块保持同一进度。
    func scroll(toProgress progress: CGFloat) {
        let clamped = min(1, max(0, progress))
        let target = clamped * max(0, contentHeight - viewportHeight)
        offset = target
        guard let scrollView, let document = scrollView.documentView else { return }
        let originY: CGFloat
        if document.isFlipped {
            originY = target
        } else {
            originY = max(0, document.bounds.height - scrollView.contentView.bounds.height - target)
        }
        scrollView.contentView.scroll(to: NSPoint(x: scrollView.contentView.bounds.origin.x, y: originY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func reset() {
        if contentHeight != 0 { contentHeight = 0 }
        if viewportHeight != 0 { viewportHeight = 0 }
        if offset != 0 { offset = 0 }
        if isDragging { isDragging = false }
        scrollView = nil
    }
}

/// 贴在事项区最右边的磨砂玻璃引条；可拖动，直接控制 SwiftUI ScrollView 背后的 NSScrollView。
struct NotesGlassScrollbar: View {
    @ObservedObject var model: NotesScrollbarModel

    var body: some View {
        GeometryReader { proxy in
            let viewport = min(model.viewportHeight, proxy.size.height)
            let content = max(model.contentHeight, viewport)
            if viewport > 0, content > viewport + 1 {
                let ratio = min(1, viewport / content)
                let thumbHeight = max(22, min(proxy.size.height, proxy.size.height * ratio))
                let travel = max(0, proxy.size.height - thumbHeight)
                let scrollable = max(1, content - viewport)
                let progress = min(1, max(0, model.offset / scrollable))
                ZStack(alignment: .topTrailing) {
                    Color.clear
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .opacity(model.isDragging ? 0.58 : 0.38)
                        .overlay(
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [.white.opacity(model.isDragging ? 0.30 : 0.20), .white.opacity(0.045)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(.white.opacity(model.isDragging ? 0.40 : 0.24), lineWidth: 0.5)
                        )
                        .shadow(color: .black.opacity(0.10), radius: 1.5, x: 0, y: 1)
                        .frame(width: 5, height: thumbHeight)
                        .offset(y: progress * travel)
                        .animation(.easeOut(duration: 0.12), value: model.isDragging)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if model.dragStartProgress == nil {
                                model.dragStartProgress = progress
                                model.beginDragging()
                            }
                            guard let start = model.dragStartProgress, travel > 0 else { return }
                            let delta = value.translation.height / travel
                            model.scroll(toProgress: start + delta)
                        }
                        .onEnded { _ in
                            model.endDragging()
                        }
                )
            }
        }
        .frame(width: 9)
        // 文字区分隔线止于 x=432pt，岛体右缘 x=450pt；让 5pt 引条中心落在间隙中点 441pt。
        .offset(x: 11.5)
        .padding(.vertical, 1)
        .accessibilityHidden(true)
    }
}

/// 放进 SwiftUI ScrollView 内容里，找到承载它的 NSScrollView，供右侧引条拖动使用。
struct NotesScrollViewResolver: NSViewRepresentable {
    @ObservedObject var model: NotesScrollbarModel

    func makeNSView(context: Context) -> NSView {
        let probe = NotesScrollProbeView()
        probe.model = model
        return probe
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? NotesScrollProbeView)?.model = model
        (nsView as? NotesScrollProbeView)?.resolveScrollView()
    }
}

final class NotesScrollProbeView: NSView {
    weak var model: NotesScrollbarModel?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resolveScrollView()
    }

    override func layout() {
        super.layout()
        resolveScrollView()
    }

    func resolveScrollView() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            var ancestor = self.superview
            while let view = ancestor {
                if let scrollView = view as? NSScrollView {
                    self.model?.attach(scrollView)
                    return
                }
                ancestor = view.superview
            }
        }
    }
}
