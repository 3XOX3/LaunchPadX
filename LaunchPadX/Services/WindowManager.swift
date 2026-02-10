import AppKit
import SwiftUI

// MARK: - 自定义覆盖面板

/// 全屏覆盖面板，可以成为 key window 以接收键盘事件
@MainActor
class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Window Manager

/// 管理启动台的全屏覆盖窗口
@MainActor
class WindowManager {
    private var panel: OverlayPanel?
    private let viewModel: LaunchPadViewModel
    private let debugLogger = DebugLogger.shared
    private var isShowing = false
    private nonisolated(unsafe) var resignObserver: Any?
    private var resignHideTask: Task<Void, Never>?

    /// 获取当前活跃屏幕（鼠标所在屏幕），回退到主屏幕
    private var activeScreen: NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
    }

    init(viewModel: LaunchPadViewModel) {
        self.viewModel = viewModel
        setupObservers()
    }

    // MARK: - Observers

    private func setupObservers() {
        // 当应用失去焦点时自动隐藏启动台
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleHideAfterResignActive()
            }
        }
    }

    private func scheduleHideAfterResignActive() {
        guard isShowing else { return }

        resignHideTask?.cancel()
        resignHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            guard let self, self.isShowing else { return }

            // 某些情况下会出现短暂失焦，稍后若又恢复活跃则不关闭。
            guard !NSApp.isActive else {
                self.debugLogger.log("window ignore resign-active hide: app became active again")
                return
            }

            self.hide(reason: "resign-active")
        }
    }

    // MARK: - Panel Creation

    private func createPanelIfNeeded() {
        guard panel == nil else { return }
        guard let screen = activeScreen else { return }

        let newPanel = OverlayPanel(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        // 窗口层级：高于所有普通窗口
        newPanel.level = .init(Int(CGWindowLevelForKey(.maximumWindow)) - 1)
        newPanel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.animationBehavior = .none
        newPanel.isMovable = false
        newPanel.isMovableByWindowBackground = false
        newPanel.acceptsMouseMovedEvents = true

        // 设置 SwiftUI 内容视图
        let launchPadView = LaunchPadView(viewModel: viewModel) { [weak self] in
            self?.hide(reason: "view-dismiss")
        }

        let hostingView = NSHostingView(rootView: launchPadView)
        hostingView.frame = screen.frame
        newPanel.contentView = hostingView

        self.panel = newPanel
    }

    // MARK: - Toggle

    func toggle() {
        if isShowing {
            hide(reason: "toggle")
        } else {
            show()
        }
    }

    // MARK: - Show

    func show() {
        guard !isShowing else { return }

        createPanelIfNeeded()
        guard let panel = panel, let screen = activeScreen else { return }

        // 更新面板尺寸以适应当前屏幕
        panel.setFrame(screen.frame, display: true)
        if let hostingView = panel.contentView {
            hostingView.frame = screen.frame
        }

        viewModel.show()
        isShowing = true
        resignHideTask?.cancel()

        // 显示动画：淡入
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }

        // 激活应用以接收键盘事件
        NSApp.activate(ignoringOtherApps: true)
        debugLogger.log("window show")
    }

    // MARK: - Hide

    func hide(reason: String = "unknown") {
        guard isShowing, let panel = panel else { return }

        isShowing = false
        resignHideTask?.cancel()
        viewModel.hide()
        debugLogger.log("window hide reason=\(reason)")

        // 隐藏动画：淡出
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
            }
        })
    }

    deinit {
        resignHideTask?.cancel()
        if let observer = resignObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
