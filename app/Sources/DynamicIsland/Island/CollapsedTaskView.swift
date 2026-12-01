import SwiftUI

/// 收起态底部的任务条：刘海那一段保持封面/音波，下面一行写任务名；进度条由 AppKit 子视图画在最下方。
struct CollapsedTaskView: View {
    let task: HarnessTask
    /// 除主任务外还在跑的任务数；最多画两层虚影，数字照实显示。
    let extraCount: Int
    let topInset: CGFloat
    var onTap: () -> Void = {}

    private var ghostCount: Int { min(extraCount, 2) }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: topInset)

            ZStack(alignment: .leading) {
                // 折叠虚影：主任务行后面露出两层淡淡的圆角边框，表示还有任务在排队/并行。
                if ghostCount > 0 {
                    ForEach(0..<ghostCount, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 9)
                            .fill(Color.white.opacity(0.022 + Double(index) * 0.012))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .stroke(Color.white.opacity(0.045), lineWidth: 0.5)
                            )
                            .frame(height: 18)
                            .padding(.leading, 18)
                            .padding(.trailing, 18 + CGFloat(index + 1) * 7)
                            .offset(y: CGFloat(index + 1) * 3)
                    }
                }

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
                    if extraCount > 0 {
                        Text("还有 \(extraCount) 个")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                    }
                    Text(task.detail)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.34))
                        .lineLimit(1)
                }
                .padding(.horizontal, 18)
                .frame(height: 18)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
