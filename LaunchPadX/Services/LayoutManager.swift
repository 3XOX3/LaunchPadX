import Foundation
import OSLog

/// 布局持久化数据项
struct LayoutItemData: Codable {
    let type: String        // "app" 或 "group"
    let id: String
    var name: String?       // 分组名称（仅 group 类型）
    var appIds: [String]?   // 分组内应用 ID 列表（仅 group 类型）
    var page: Int?          // 所在页面（0-based）
}

/// 布局数据（用于 JSON 序列化）
struct LayoutData: Codable {
    var items: [LayoutItemData]
    var version: Int = 1
}

/// 管理启动台布局的持久化存储
class LayoutManager {
    private let fileURL: URL
    private let ioQueue = DispatchQueue(label: "com.axion.LaunchPadX.layout-io", qos: .utility)

    init() {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        let appDir = appSupport.appendingPathComponent("LaunchPadX")
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        fileURL = appDir.appendingPathComponent("layout.json")
    }

    /// 保存布局到磁盘（异步写入，不阻塞主线程）
    func save(pages: [[LaunchPadItem]]) {
        let layoutItems = pages.enumerated().flatMap { pageIndex, pageItems in
            pageItems.map { item -> LayoutItemData in
                switch item {
                case .app(let app):
                    return LayoutItemData(type: "app", id: app.id, page: pageIndex)
                case .group(let group):
                    return LayoutItemData(
                        type: "group",
                        id: group.id,
                        name: group.name,
                        appIds: group.apps.map(\.id),
                        page: pageIndex
                    )
                }
            }
        }
        let data = LayoutData(items: layoutItems)
        let targetURL = fileURL
        ioQueue.async {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = .prettyPrinted
                let encoded = try encoder.encode(data)
                try encoded.write(to: targetURL, options: .atomic)
            } catch {
                print("[LaunchPadX] 保存布局失败: \(error)")
            }
        }
    }

    /// 从磁盘加载布局（同步读取，仅在启动时调用）
    func load() -> LayoutData? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(LayoutData.self, from: data)
    }

    /// 重置布局（删除保存的文件）
    func reset() {
        let targetURL = fileURL
        ioQueue.async {
            try? FileManager.default.removeItem(at: targetURL)
        }
    }
}

@MainActor
final class DebugLogger {
    static let shared = DebugLogger()

    private let logger = Logger(subsystem: "com.axion.LaunchPadX", category: "Debug")
    private let writeQueue = DispatchQueue(label: "com.axion.LaunchPadX.debug-log")
    private let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    let logFileURL: URL

    var logFilePath: String {
        logFileURL.path
    }

    private init() {
        let logsDir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("LaunchPadX", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        logFileURL = logsDir.appendingPathComponent("drag-debug.log")
    }

    func log(_ message: String) {
        let line = "[\(formatter.string(from: Date()))] \(message)"
        logger.debug("\(line, privacy: .public)")
        append(line + "\n")
    }

    func drag(_ message: String) {
        log("[Drag] \(message)")
    }

    private func append(_ text: String) {
        writeQueue.async { [logFileURL] in
            guard let data = text.data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: logFileURL.path) {
                if let handle = try? FileHandle(forWritingTo: logFileURL) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                }
            } else {
                try? data.write(to: logFileURL)
            }
        }
    }
}
