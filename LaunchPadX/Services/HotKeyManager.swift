import AppKit

/// 全局快捷键管理器
/// 监听 Command（⌘）键来切换启动台
/// - 双击 ⌘ 打开启动台
/// - 单击 ⌘ 关闭启动台（仅在启动台已打开时）
/// - 配合其他键（如 ⌘C、⌘Space）时不触发
final class HotKeyManager: @unchecked Sendable {
    static let shared = HotKeyManager()

    private let lock = NSLock()
    private var _onOpen: (() -> Void)?
    private var _onClose: (() -> Void)?
    private var _isLaunchPadVisible: (() -> Bool)?

    /// Command 键按下的时间戳
    private var commandDownTime: Date?
    /// 是否为单独按下（无其他修饰键/普通键）
    private var commandAlone: Bool = false
    /// 上一次有效单击的时间（用于检测双击）
    private var lastSingleTapTime: Date = .distantPast
    /// 防抖：上次触发时间
    private var lastTriggerTime: Date = .distantPast

    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var localKeyMonitor: Any?

    /// 单次按键最大时长（超过视为长按，不触发）
    private let maxTapDuration: TimeInterval = 0.3
    /// 双击判定的最大间隔
    private let doubleTapInterval: TimeInterval = 0.45
    /// 两次触发的最小间隔
    private let minTriggerInterval: TimeInterval = 0.35

    let shortcutDescription: String = "双击 ⌘ Command"

    /// 打开启动台的回调
    var onOpen: (() -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _onOpen }
        set { lock.lock(); defer { lock.unlock() }; _onOpen = newValue }
    }

    /// 关闭启动台的回调
    var onClose: (() -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _onClose }
        set { lock.lock(); defer { lock.unlock() }; _onClose = newValue }
    }

    /// 查询启动台是否可见
    var isLaunchPadVisible: (() -> Bool)? {
        get { lock.lock(); defer { lock.unlock() }; return _isLaunchPadVisible }
        set { lock.lock(); defer { lock.unlock() }; _isLaunchPadVisible = newValue }
    }

    private init() {}

    // MARK: - Register / Unregister

    func register() {
        unregister()

        // 全局监听：当应用不活跃时检测 Command 键
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
        }

        // 本地监听：当应用活跃时检测 Command 键
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
            return event
        }

        // 本地监听：检测是否有其他键按下（排除 ⌘C 等组合键）
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            self?.handleKeyDown()
            return event
        }

        print("[LaunchPadX] 快捷键已注册: \(shortcutDescription)")
    }

    func unregister() {
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m); globalFlagsMonitor = nil }
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m); localFlagsMonitor = nil }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m); localKeyMonitor = nil }
        commandDownTime = nil
        commandAlone = false
        lastSingleTapTime = .distantPast
    }

    // MARK: - Event Handling

    private func handleFlagsChanged(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasCommand = flags.contains(.command)
        let commandReleased = !hasCommand

        if hasCommand && commandDownTime == nil {
            // Command 按下（开始追踪）
            commandDownTime = Date()
            commandAlone = true
        } else if hasCommand && commandAlone {
            // Command 仍被按住，但出现了额外的修饰键标志
            if let dt = commandDownTime, Date().timeIntervalSince(dt) < 0.15 {
                // 150ms 内的额外标志视为键盘/输入法伪影，忽略
            } else {
                // 超过 150ms 后出现其他修饰键 → 用户在按组合键
                commandAlone = false
                commandDownTime = nil
            }
        } else if commandReleased && commandAlone {
            // Command 松开 — 判断是否为一次有效点按
            let downTime = commandDownTime
            commandDownTime = nil
            commandAlone = false

            guard let downTime else { return }
            let tapDuration = Date().timeIntervalSince(downTime)
            guard tapDuration < maxTapDuration else { return }

            let now = Date()
            let visible = isLaunchPadVisible?() ?? false
            let sinceLastTap = now.timeIntervalSince(lastSingleTapTime)

            if visible {
                // 启动台已打开：单击 ⌘ 即可关闭
                let sinceLastTrigger = now.timeIntervalSince(lastTriggerTime)
                guard sinceLastTrigger > minTriggerInterval else { return }
                lastTriggerTime = now
                lastSingleTapTime = .distantPast
                onClose?()
            } else {
                // 启动台未打开：需要双击 ⌘ 才能打开
                if sinceLastTap < doubleTapInterval {
                    // 双击！打开启动台
                    let sinceLastTrigger = now.timeIntervalSince(lastTriggerTime)
                    guard sinceLastTrigger > minTriggerInterval else { return }
                    lastTriggerTime = now
                    lastSingleTapTime = .distantPast
                    onOpen?()
                } else {
                    // 记录第一次点按，等待第二次
                    lastSingleTapTime = now
                }
            }
        } else {
            // 有其他修饰键参与或 Command 未被追踪时释放
            commandAlone = false
            commandDownTime = nil
            lastSingleTapTime = .distantPast
        }
    }

    /// 有其他按键按下时取消 Command 单独触发（防止 ⌘C 等误触）
    private func handleKeyDown() {
        commandAlone = false
        lastSingleTapTime = .distantPast
    }

    deinit {
        unregister()
    }
}
