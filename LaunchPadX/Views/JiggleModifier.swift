import SwiftUI

/// 图标抖动效果修饰器（仿 iOS / macOS Launchpad 编辑模式）
struct JiggleModifier: ViewModifier {
    let isActive: Bool
    let seed: Int

    @State private var angle: Double = 0

    // 每个图标的幅度和速度略有不同，看起来更自然
    private var amplitude: Double {
        1.8 + Double(abs(seed) % 10) * 0.15
    }

    private var duration: Double {
        0.09 + Double(abs(seed) % 6) * 0.008
    }

    private var delay: Double {
        Double(abs(seed) % 12) * 0.012
    }

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(angle))
            .onAppear {
                if isActive {
                    startJiggle()
                }
            }
            .onChange(of: isActive) { _, active in
                if active {
                    startJiggle()
                } else {
                    stopJiggle()
                }
            }
    }

    private func startJiggle() {
        // 先设置起始偏移
        angle = -amplitude
        // 延迟启动，让每个图标不同步
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            withAnimation(
                .easeInOut(duration: duration)
                .repeatForever(autoreverses: true)
            ) {
                angle = amplitude
            }
        }
    }

    private func stopJiggle() {
        withAnimation(.easeOut(duration: 0.15)) {
            angle = 0
        }
    }
}

extension View {
    /// 添加抖动效果
    func jiggle(isActive: Bool, seed: Int) -> some View {
        modifier(JiggleModifier(isActive: isActive, seed: seed))
    }
}
