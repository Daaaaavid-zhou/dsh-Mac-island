import AppKit
import SwiftUI
import QuartzCore

/// 任务标题由 HarnessService 推送过来，单独用一个 ObservableObject 承载，
/// 这样重复弹提示时只换文字，不用重建整个面板。
@MainActor
final class TaskToastModel: ObservableObject {
    @Published var title: String = ""
}

struct TaskToastView: View {
    @ObservedObject var model: TaskToastModel
    var onTap: () -> Void

    private let accent = Color(red: 0.26, green: 0.84, blue: 0.52)

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.title.isEmpty ? "任务完成" : model.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text("任务完成 · DeepSeek Harness")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture(perform: onTap)
    }
}

/// 任务完成后从刘海下方滑出的小提示，4 秒后自动淡出，点一下可提前关掉。
@MainActor
final class TaskToastController {
    static let shared = TaskToastController()

    private let model = TaskToastModel()
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?

    private let size = CGSize(width: 380, height: 56)

    private init() {}

    func show(title: String) {
        let screen = ScreenGeometry.targetScreen()
        let bar = ScreenGeometry.barHeight(screen)
        // 岛收起时贴在刘海下面；岛展开时挪到面板下方，避免盖住正在看的内容
        var y = screen.frame.maxY - bar - 12 - size.height
        if let island = IslandWindowController.shared, island.isExpanded {
            y = island.panelFrame.minY - 10 - size.height
        }
        let frame = CGRect(
            x: screen.frame.midX - size.width / 2,
            y: y,
            width: size.width,
            height: size.height
        )

        let panel = self.panel ?? makePanel()
        self.panel = panel
        model.title = title

        dismissWork?.cancel()
        hideWork?.cancel()

        panel.setFrame(frame, display: false)
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.0)
            panel.animator().alphaValue = 1
        }

        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2, execute: work)
    }

    func dismiss() {
        guard let panel, panel.isVisible, panel.alphaValue > 0.01 else { return }
        dismissWork?.cancel()
        hideWork?.cancel()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        }

        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                panel.orderOut(nil)
                panel.alphaValue = 0
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(
            rootView: TaskToastView(model: model, onTap: { [weak self] in
                MainActor.assumeIsolated { self?.dismiss() }
            })
        )
        return panel
    }
}
