import SwiftUI

/// 单个应用图标视图
struct AppIconView: View {
    let app: AppInfo
    var isEditMode: Bool = false
    var isMergeTarget: Bool = false
    let onTap: () -> Void

    @State private var isHovering = false
    @State private var isPressed = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                // 应用图标
                Image(nsImage: app.icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 82, height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(
                        color: .black.opacity(isHovering ? 0.45 : 0.25),
                        radius: isHovering ? 12 : 6,
                        y: isHovering ? 6 : 3
                    )
                    .scaleEffect(isPressed ? 0.82 : (isHovering && !isEditMode ? 1.12 : 1.0))
                    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isPressed)
                    .animation(.easeOut(duration: 0.2), value: isHovering)

                // 合并建组高亮框
                if isMergeTarget {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(.white.opacity(0.15))
                        .frame(width: 90, height: 90)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.6), lineWidth: 2)
                        )
                        .offset(x: -4, y: -4)
                        .transition(.scale.combined(with: .opacity))
                }
            }

            // 应用名称
            Text(app.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 120, height: 34)
                .opacity(0.9)
        }
        .frame(width: 136, height: 142)
        // 抖动效果（编辑模式）
        .jiggle(isActive: isEditMode, seed: app.id.hashValue)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        .onTapGestureIf(!isEditMode) {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) {
                isPressed = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                isPressed = false
                onTap()
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func onTapGestureIf(_ enabled: Bool, perform action: @escaping () -> Void) -> some View {
        if enabled {
            self.onTapGesture(perform: action)
        } else {
            self
        }
    }
}
