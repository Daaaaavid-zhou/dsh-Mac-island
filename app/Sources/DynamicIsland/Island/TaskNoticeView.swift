import SwiftUI

/// 任务完成提示：直接排在岛里面（岛会临时往下长高一点把它露出来）。
/// 不套胶囊，绿色勾和文字直接落在岛的黑色底上。
struct TaskNoticeView: View {
    var title: String

    private let green = Color(red: 0.30, green: 0.85, blue: 0.52)

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(green)

            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)

            Spacer(minLength: 8)

            Text("任务完成")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.34))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 20)
    }
}
