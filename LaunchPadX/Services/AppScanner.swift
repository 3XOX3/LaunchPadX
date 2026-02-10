import AppKit
import Foundation

/// 扫描系统中已安装的应用
class AppScanner {

    /// 要扫描的目录列表
    private let searchPaths: [URL] = {
        var paths: [URL] = []

        // 主应用目录
        paths.append(URL(fileURLWithPath: "/Applications"))

        // 系统应用
        paths.append(URL(fileURLWithPath: "/System/Applications"))

        // 系统工具
        paths.append(URL(fileURLWithPath: "/System/Applications/Utilities"))

        // 用户应用目录
        if let userApps = FileManager.default.urls(
            for: .applicationDirectory,
            in: .userDomainMask
        ).first {
            paths.append(userApps)
        }

        return paths
    }()

    /// 扫描所有应用并返回排序后的结果
    func scanApplications() -> [AppInfo] {
        var apps: [AppInfo] = []
        var seenIdentifiers: Set<String> = []

        for searchPath in searchPaths {
            scanDirectory(searchPath, into: &apps, seen: &seenIdentifiers, recursive: false)
        }

        // 按名称排序
        return apps.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// 扫描指定目录中的应用
    private func scanDirectory(
        _ directory: URL,
        into apps: inout [AppInfo],
        seen: inout Set<String>,
        recursive: Bool
    ) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in contents {
            if url.pathExtension == "app" {
                addApp(at: url, into: &apps, seen: &seen)
            } else if recursive {
                // 递归扫描子目录
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                   isDir.boolValue {
                    scanDirectory(url, into: &apps, seen: &seen, recursive: true)
                }
            }
        }
    }

    /// 将找到的应用添加到列表中
    private func addApp(at url: URL, into apps: inout [AppInfo], seen: inout Set<String>) {
        let bundle = Bundle(url: url)
        let bundleId = bundle?.bundleIdentifier ?? url.path

        // 跳过重复
        guard !seen.contains(bundleId) else { return }
        seen.insert(bundleId)

        // 跳过自身
        if bundleId == Bundle.main.bundleIdentifier { return }

        // 获取应用名称（优先使用本地化名称）
        let name = localizedAppName(for: bundle, url: url)

        // 获取应用图标
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 128, height: 128)

        let appInfo = AppInfo(
            id: bundleId,
            name: name,
            path: url,
            icon: icon,
            bundleIdentifier: bundle?.bundleIdentifier
        )

        apps.append(appInfo)
    }

    /// 获取应用的本地化名称
    private func localizedAppName(for bundle: Bundle?, url: URL) -> String {
        // 优先使用本地化的 DisplayName
        if let localizedName = bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String {
            return localizedName
        }
        if let localizedName = bundle?.localizedInfoDictionary?["CFBundleName"] as? String {
            return localizedName
        }
        // 再使用 Info.plist 中的名称
        if let displayName = bundle?.infoDictionary?["CFBundleDisplayName"] as? String {
            return displayName
        }
        if let bundleName = bundle?.infoDictionary?["CFBundleName"] as? String {
            return bundleName
        }
        // 最后使用文件名
        return url.deletingPathExtension().lastPathComponent
    }
}
