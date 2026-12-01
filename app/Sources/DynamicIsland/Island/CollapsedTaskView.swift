import SwiftUI

/// 收起态底部的任务条：刘海那一段保持封面/音波，下面一行写任务名；进度条由 AppKit 子视图画在最下方。
struct CollapsedTaskView: View {
    let task: HarnessTask
    let topInset: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: topInset)

            HStack(spacing: 7) {
                Circle()
                    .fill(Color(red: 0.44, green: 0.68, blue: 0.97))
                    .frame(width: 5, height: 5)
                Text(task.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Text(task.detail)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.34))
                    .lineLimit(1)
            }
            .padding(.horizontal, 18)
            .frame(height: 18)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
}
