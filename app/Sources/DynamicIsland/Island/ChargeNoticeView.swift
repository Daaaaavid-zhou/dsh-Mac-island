import SwiftUI

/// 充到设定容量时的岛内提示：不点击跳转，和任务完成提示共用同一条位置。
struct ChargeNoticeView: View {
    var title: String

    private let amber = Color(red: 1.00, green: 0.72, blue: 0.20)

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "battery.100percent.bolt")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(amber)

            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)

            Spacer(minLength: 8)

            Text("充电提醒")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.34))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
