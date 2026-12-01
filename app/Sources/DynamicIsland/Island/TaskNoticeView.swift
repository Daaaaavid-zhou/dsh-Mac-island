import SwiftUI

/// 任务完成提示条：直接画在岛里面（岛会临时往下长高一点把它露出来），
/// 不再像以前那样另开一个悬浮窗口。
struct TaskNoticeView: View {
    var title: String

    private let green = Color(red: 0.30, green: 0.85, blue: 0.52)

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(green)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("任务完成 · DeepSeek Harness")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)
        }
        .padding(.horizontal, 15)
        .frame(width: 404, height: 46, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
        )
    }
}
