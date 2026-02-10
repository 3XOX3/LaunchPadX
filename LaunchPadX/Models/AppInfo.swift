import AppKit

/// 表示一个已安装的 macOS 应用
struct AppInfo: Identifiable, Hashable {
    /// 唯一标识符（使用 bundle identifier 或路径）
    let id: String
    /// 应用显示名称
    let name: String
    /// 应用的文件路径
    let path: URL
    /// 应用图标
    let icon: NSImage
    /// Bundle Identifier（可选）
    let bundleIdentifier: String?

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: AppInfo, rhs: AppInfo) -> Bool {
        lhs.id == rhs.id
    }
}
