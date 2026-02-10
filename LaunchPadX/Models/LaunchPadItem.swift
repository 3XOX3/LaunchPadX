import AppKit
import Foundation

/// 启动台中的一个项目：可以是单个应用，也可以是应用分组
enum LaunchPadItem: Identifiable, Equatable {
    case app(AppInfo)
    case group(AppGroup)

    var id: String {
        switch self {
        case .app(let app): return app.id
        case .group(let group): return group.id
        }
    }

    var isApp: Bool {
        if case .app = self { return true }
        return false
    }

    var isGroup: Bool {
        if case .group = self { return true }
        return false
    }

    var appInfo: AppInfo? {
        if case .app(let info) = self { return info }
        return nil
    }

    var groupInfo: AppGroup? {
        if case .group(let group) = self { return group }
        return nil
    }

    static func == (lhs: LaunchPadItem, rhs: LaunchPadItem) -> Bool {
        lhs.id == rhs.id
    }
}

/// 应用分组（文件夹）
struct AppGroup: Identifiable, Equatable {
    let id: String
    var name: String
    var apps: [AppInfo]

    init(id: String = UUID().uuidString, name: String = "新建文件夹", apps: [AppInfo] = []) {
        self.id = id
        self.name = name
        self.apps = apps
    }

    static func == (lhs: AppGroup, rhs: AppGroup) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.apps.map(\.id) == rhs.apps.map(\.id)
    }
}
