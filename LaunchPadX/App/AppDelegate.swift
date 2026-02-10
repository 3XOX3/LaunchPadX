import AppKit
import SwiftUI

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var windowManager: WindowManager?
    private var viewModel: LaunchPadViewModel?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 隐藏 Dock 图标，只在菜单栏显示
        NSApp.setActivationPolicy(.accessory)

        DebugLogger.shared.log("App launched. Log file: \(DebugLogger.shared.logFilePath)")

        // 初始化 ViewModel
        viewModel = LaunchPadViewModel()

        setupStatusBar()
        setupWindowManager()
        setupHotKey()
    }

    // MARK: - Status Bar

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem?.button {
            if let image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "LaunchPad X") {
                image.isTemplate = true
                button.image = image
            }
        }

        let menu = NSMenu()

        let showItem = NSMenuItem(
            title: "显示 / 隐藏 LaunchPad X",
            action: #selector(toggleLaunchPad),
            keyEquivalent: ""
        )
        showItem.target = self
        menu.addItem(showItem)

        menu.addItem(NSMenuItem.separator())

        let aboutItem = NSMenuItem(
            title: "关于 LaunchPad X",
            action: #selector(showAbout),
            keyEquivalent: ""
        )
        aboutItem.target = self
        menu.addItem(aboutItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: "退出 LaunchPad X",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    // MARK: - Window Manager

    private func setupWindowManager() {
        guard let viewModel = viewModel else { return }
        windowManager = WindowManager(viewModel: viewModel)
    }

    // MARK: - Hot Key

    private func setupHotKey() {
        HotKeyManager.shared.onOpen = { [weak self] in
            DispatchQueue.main.async {
                self?.windowManager?.show()
            }
        }
        HotKeyManager.shared.onClose = { [weak self] in
            DispatchQueue.main.async {
                self?.windowManager?.hide(reason: "hotkey-close")
            }
        }
        HotKeyManager.shared.isLaunchPadVisible = { [weak self] in
            self?.viewModel?.isVisible ?? false
        }
        HotKeyManager.shared.register()
    }

    // MARK: - Actions

    @objc private func toggleLaunchPad() {
        windowManager?.toggle()
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "LaunchPad X"
        alert.informativeText = """
        版本 1.0.0

        一个优雅的 macOS 应用启动器，
        替代被移除的 Launchpad。

        快捷键: \(HotKeyManager.shared.shortcutDescription)
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "确定")
        alert.runModal()
    }

    @objc private func quitApp() {
        HotKeyManager.shared.unregister()
        NSApp.terminate(nil)
    }
}
