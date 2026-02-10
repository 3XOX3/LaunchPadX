import SwiftUI

/// 启动台主视图模型
@MainActor
class LaunchPadViewModel: ObservableObject {

    // MARK: - Published Properties

    /// 当前页的项目（每页独立）
    @Published var items: [LaunchPadItem] = []
    @Published var searchText: String = ""
    @Published var currentPage: Int = 0
    @Published var isVisible: Bool = false

    /// 页面切换方向：1 向右翻页，-1 向左翻页
    @Published var pageTransitionDirection: Int = 1

    /// 编辑模式（编组模式）
    @Published var isEditMode: Bool = false

    // 拖拽状态
    @Published var draggedItem: LaunchPadItem?
    @Published var hoverTarget: LaunchPadItem?
    @Published var isGroupMergeReady: Bool = false

    // 分组展开状态（点击展开/收起）
    @Published var expandedGroupId: String?

    // 分组重命名
    @Published var editingGroupId: String?

    // MARK: - Private

    private let appScanner = AppScanner()
    private let layoutManager = LayoutManager()
    private let debugLogger = DebugLogger.shared
    private var didRepairLayoutDuringLoad: Bool = false

    /// 全量分页数据（页面独立，不自动回流）
    private var pages: [[LaunchPadItem]] = [[]]

    private var hoverTask: Task<Void, Never>?
    private var hoverStartDate: Date?
    private let mergeHoverThreshold: TimeInterval = 0.35

    /// 当前拖拽起始页面
    private var dragSourcePage: Int?

    // 事件监听（Option 键）
    private var eventMonitor: Any?
    /// 追踪 Option 键是否被单独按下（排除组合键误触）
    private var optionKeyDownAlone: Bool = false

    // MARK: - Grid Metrics

    /// 图标放大约 1.3 倍
    var iconSize: CGFloat { 64 * 1.3 }
    var itemSlotWidth: CGFloat { max(136, iconSize + 54) }
    var itemSlotHeight: CGFloat { max(142, iconSize + 56) }

    /// 左右边缘预留约 2 个图标距离
    var pageHorizontalPadding: CGFloat { itemSlotWidth * 2 }

    private var minimumGridSpacing: CGFloat { 16 }

    var gridColumns: Int {
        guard let screen = NSScreen.main else { return 7 }
        let availableWidth = max(240, screen.frame.width - pageHorizontalPadding * 2)
        return max(1, Int((availableWidth + minimumGridSpacing) / (itemSlotWidth + minimumGridSpacing)))
    }

    var gridRows: Int {
        guard let screen = NSScreen.main else { return 4 }
        // 始终使用较大的预留值（普通模式）计算行数，确保分页容量在编辑/普通模式间保持一致
        let topAndBottomReserve: CGFloat = 310
        let availableHeight = max(200, screen.frame.height - topAndBottomReserve)
        return max(1, Int((availableHeight + minimumGridSpacing) / (itemSlotHeight + minimumGridSpacing)))
    }

    var gridHorizontalSpacing: CGFloat {
        guard let screen = NSScreen.main else { return minimumGridSpacing }
        let cols = max(1, gridColumns)
        if cols == 1 { return 0 }
        let availableWidth = max(240, screen.frame.width - pageHorizontalPadding * 2)
        let occupied = CGFloat(cols) * itemSlotWidth
        let free = max(0, availableWidth - occupied)
        return max(minimumGridSpacing, free / CGFloat(cols - 1))
    }

    var itemsPerPage: Int { gridColumns * gridRows }

    // MARK: - Computed: Display

    var allApps: [AppInfo] {
        pages
            .flatMap { $0 }
            .flatMap { item -> [AppInfo] in
                switch item {
                case .app(let app): return [app]
                case .group(let group): return group.apps
                }
            }
    }

    private var searchResults: [LaunchPadItem] {
        guard !searchText.isEmpty else { return [] }
        let query = searchText.lowercased()

        // 搜索单个应用
        let matchingApps: [LaunchPadItem] = allApps
            .filter { app in
                app.name.localizedCaseInsensitiveContains(query)
                || (app.bundleIdentifier?.localizedCaseInsensitiveContains(query) ?? false)
            }
            .map { .app($0) }

        // 搜索分组名称
        let matchingGroups: [LaunchPadItem] = pages
            .flatMap { $0 }
            .filter { item in
                if case .group(let group) = item {
                    return group.name.localizedCaseInsensitiveContains(query)
                }
                return false
            }

        // 分组放前面，去重（分组内应用已在 matchingApps 中出现的保留）
        var seen: Set<String> = []
        var results: [LaunchPadItem] = []
        for item in matchingGroups + matchingApps {
            guard !seen.contains(item.id) else { continue }
            seen.insert(item.id)
            results.append(item)
        }
        return results
    }

    var totalPages: Int {
        if searchText.isEmpty {
            return max(1, pages.count)
        }
        return max(1, Int(ceil(Double(searchResults.count) / Double(max(1, itemsPerPage)))))
    }

    var currentPageItems: [LaunchPadItem] {
        if searchText.isEmpty {
            return items
        }
        let start = currentPage * itemsPerPage
        let end = min(start + itemsPerPage, searchResults.count)
        guard start < searchResults.count else { return [] }
        return Array(searchResults[start..<end])
    }

    // MARK: - Init

    init(loadInitialItems: Bool = true) {
        if loadInitialItems {
            loadItems()
        }
    }

    // MARK: - Event Monitoring (Option 键)

    func startEventMonitoring() {
        stopEventMonitoring()

        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged]
        ) { [weak self] event in
            self?.handleEvent(event)
            return event
        }
    }

    func stopEventMonitoring() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private nonisolated func handleEvent(_ event: NSEvent) {
        let eventType = event.type
        let modifierFlags = event.modifierFlags

        Task { @MainActor [weak self] in
            self?.processEvent(type: eventType, modifiers: modifierFlags)
        }
    }

    private func processEvent(type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags) {
        switch type {
        case .flagsChanged:
            let hasOption = modifiers.contains(.option)
            let hasOtherModifiers = !modifiers.intersection([.command, .control, .shift]).isEmpty

            if hasOption && !hasOtherModifiers {
                // Option 单独按下，标记等待松开时触发
                optionKeyDownAlone = true
            } else if !hasOption && optionKeyDownAlone {
                // Option 松开且之前是单独按下的，触发编辑模式
                optionKeyDownAlone = false
                if !isEditMode {
                    enterEditMode()
                }
            } else {
                // 有其他修饰键组合，取消单独触发
                optionKeyDownAlone = false
            }

        default:
            break
        }
    }

    // MARK: - Edit Mode

    func enterEditMode() {
        guard !isEditMode else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            isEditMode = true
        }
        expandedGroupId = nil
        debugLogger.drag("enter grouping mode")
    }

    func exitEditMode() {
        guard isEditMode else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            isEditMode = false
            editingGroupId = nil
            draggedItem = nil
            hoverTarget = nil
            isGroupMergeReady = false
        }
        hoverTask?.cancel()
        hoverStartDate = nil
        dragSourcePage = nil
        debugLogger.drag("exit grouping mode")
    }

    // MARK: - Load & Save

    func loadItems() {
        let scannedApps = appScanner.scanApplications()
        didRepairLayoutDuringLoad = false

        if let layoutData = layoutManager.load() {
            pages = buildPages(from: layoutData, scannedApps: scannedApps)
            if didRepairLayoutDuringLoad {
                layoutManager.save(pages: pages)
                debugLogger.log("load layout repaired and persisted")
            }
        } else {
            // 首次启动：按分页容量切分，避免所有应用挤在一页导致不可见
            let allItems = scannedApps.map { LaunchPadItem.app($0) }
            let pageSize = max(1, itemsPerPage)
            if allItems.count <= pageSize {
                pages = [allItems]
            } else {
                pages = stride(from: 0, to: allItems.count, by: pageSize).map { start in
                    Array(allItems[start..<min(start + pageSize, allItems.count)])
                }
            }
        }

        if pages.isEmpty {
            pages = [[]]
        }

        currentPage = min(currentPage, pages.count - 1)
        syncCurrentPageItemsFromPages()

        let pageSummary = pages.enumerated()
            .map { "\($0.offset):\($0.element.count)" }
            .joined(separator: ",")
        debugLogger.log(
            "load items scanned=\(scannedApps.count) pages=\(pages.count) current=\(currentPage) counts=[\(pageSummary)]"
        )
    }

    private func buildPages(from layout: LayoutData, scannedApps: [AppInfo]) -> [[LaunchPadItem]] {
        let appMap = Dictionary(
            scannedApps.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var usedAppIds: Set<String> = []
        var result: [[LaunchPadItem]] = []
        var skippedLayoutItemCount = 0
        let usesLegacyLinearLayout = !layout.items.isEmpty && layout.items.allSatisfy { $0.page == nil }
        var repairedLayout = false

        func ensurePage(_ index: Int) {
            guard index >= 0 else { return }
            while result.count <= index {
                result.append([])
            }
        }

        for layoutItem in layout.items {
            let pageIndex = max(0, layoutItem.page ?? 0)

            switch layoutItem.type {
            case "app":
                if let app = appMap[layoutItem.id] {
                    guard !usedAppIds.contains(app.id) else { continue }
                    ensurePage(pageIndex)
                    result[pageIndex].append(.app(app))
                    usedAppIds.insert(layoutItem.id)
                } else {
                    skippedLayoutItemCount += 1
                }
            case "group":
                var groupApps: [AppInfo] = []
                for appId in (layoutItem.appIds ?? []) {
                    guard let app = appMap[appId], !usedAppIds.contains(app.id) else { continue }
                    groupApps.append(app)
                }
                if !groupApps.isEmpty {
                    ensurePage(pageIndex)
                    let group = AppGroup(
                        id: layoutItem.id,
                        name: layoutItem.name ?? "未命名",
                        apps: groupApps
                    )
                    result[pageIndex].append(.group(group))
                    usedAppIds.formUnion(groupApps.map(\.id))
                } else {
                    skippedLayoutItemCount += 1
                }
            default:
                break
            }
        }

        if result.isEmpty {
            result = [[]]
        }

        let remainingApps = scannedApps.filter { !usedAppIds.contains($0.id) }.map { LaunchPadItem.app($0) }
        if !remainingApps.isEmpty {
            let fallbackPageIndex = result.lastIndex(where: { !$0.isEmpty }) ?? 0
            ensurePage(fallbackPageIndex)
            result[fallbackPageIndex].append(contentsOf: remainingApps)
        }

        // 页面坑位上限保护：单页超量时按容量切分，保证所有图标都可见可操作。
        let pageSize = max(1, itemsPerPage)
        if result.contains(where: { $0.count > pageSize }) {
            var splitPages: [[LaunchPadItem]] = []
            for page in result {
                if page.isEmpty {
                    splitPages.append([])
                    continue
                }
                var start = 0
                while start < page.count {
                    splitPages.append(Array(page[start..<min(start + pageSize, page.count)]))
                    start += pageSize
                }
            }
            result = splitPages
            repairedLayout = true
        }

        // 兼容旧版本线性布局（无 page 字段）：按当前分页容量切分。
        if usesLegacyLinearLayout {
            let flattened = result.flatMap { $0 }
            result = stride(from: 0, to: flattened.count, by: pageSize).map { start in
                Array(flattened[start..<min(start + pageSize, flattened.count)])
            }
            repairedLayout = true
        }

        // 自动修复前后空页，避免出现“第一页空，内容都在后页”的现象。
        while result.count > 1, result.first?.isEmpty == true {
            result.removeFirst()
            repairedLayout = true
        }
        while result.count > 1, result.last?.isEmpty == true {
            result.removeLast()
            repairedLayout = true
        }

        if result.isEmpty {
            result = [[]]
        }

        if skippedLayoutItemCount > 0 {
            debugLogger.log("load layout skipped stale items=\(skippedLayoutItemCount)")
            repairedLayout = true
        }

        didRepairLayoutDuringLoad = repairedLayout

        return result
    }

    private func ensurePageExists(_ index: Int) {
        guard index >= 0 else { return }
        while pages.count <= index {
            pages.append([])
        }
    }

    private func syncCurrentPageItemsFromPages() {
        ensurePageExists(currentPage)
        items = pages[currentPage]
    }

    private func persistCurrentPageToPages() {
        ensurePageExists(currentPage)
        pages[currentPage] = items
    }

    func saveLayout() {
        persistCurrentPageToPages()
        layoutManager.save(pages: pages)
    }

    // MARK: - App Launch

    func launchApp(_ app: AppInfo) {
        guard !isEditMode else { return }
        NSWorkspace.shared.open(app.path)
        expandedGroupId = nil
        hide()
    }

    // MARK: - Show / Hide

    func show() {
        searchText = ""
        currentPage = 0
        expandedGroupId = nil
        editingGroupId = nil
        isEditMode = false
        dragSourcePage = nil
        loadItems()
        isVisible = true
        startEventMonitoring()
    }

    func hide() {
        isVisible = false
        isEditMode = false
        expandedGroupId = nil
        editingGroupId = nil
        dragSourcePage = nil
        stopEventMonitoring()
    }

    // MARK: - Pagination

    func goToPage(_ page: Int, allowCreate: Bool = false, animated: Bool = true) {
        guard searchText.isEmpty else {
            let clamped = max(0, min(page, totalPages - 1))
            if clamped != currentPage {
                pageTransitionDirection = clamped > currentPage ? 1 : -1
                if animated {
                    withAnimation(.easeInOut(duration: 0.28)) {
                        currentPage = clamped
                    }
                } else {
                    currentPage = clamped
                }
            }
            return
        }

        persistCurrentPageToPages()

        var target = page
        if allowCreate && target >= pages.count {
            while pages.count <= target {
                pages.append([])
            }
        }

        target = max(0, min(target, pages.count - 1))

        if target != currentPage {
            pageTransitionDirection = target > currentPage ? 1 : -1
            if animated {
                withAnimation(.easeInOut(duration: 0.28)) {
                    currentPage = target
                }
            } else {
                currentPage = target
            }
            syncCurrentPageItemsFromPages()
            debugLogger.drag("page switch -> \(currentPage)")
        } else {
            syncCurrentPageItemsFromPages()
        }
    }

    func nextPage(allowCreate: Bool = false) {
        if currentPage < totalPages - 1 {
            goToPage(currentPage + 1)
        } else if allowCreate && searchText.isEmpty {
            goToPage(currentPage + 1, allowCreate: true)
        }
    }

    func previousPage() {
        if currentPage > 0 {
            goToPage(currentPage - 1)
        }
    }

    // MARK: - Drag & Drop

    func startDrag(item: LaunchPadItem) {
        guard searchText.isEmpty else { return }
        draggedItem = item
        dragSourcePage = currentPage
        expandedGroupId = nil
        debugLogger.drag("start drag item=\(item.id) mode=\(isEditMode ? "grouping" : "reorder") sourcePage=\(currentPage)")
    }

    func dragEntered(target: LaunchPadItem) {
        guard let dragged = draggedItem,
              dragged.id != target.id,
              searchText.isEmpty
        else { return }

        if hoverTarget?.id == target.id {
            return
        }

        if isEditMode {
            // 编组模式：只做建组，不做重排
            hoverTarget = target
            isGroupMergeReady = false
            hoverTask?.cancel()
            hoverStartDate = Date()
            debugLogger.drag("entered group-target=\(target.id) dragged=\(dragged.id)")

            hoverTask = Task { @MainActor [weak self] in
                let thresholdMs = UInt64((self?.mergeHoverThreshold ?? 0.35) * 1000)
                try? await Task.sleep(for: .milliseconds(Int(thresholdMs)))
                guard !Task.isCancelled else { return }
                if self?.hoverTarget?.id == target.id {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        self?.isGroupMergeReady = true
                    }
                    self?.debugLogger.drag("merge-ready target=\(target.id)")
                }
            }
            return
        }

        // 普通模式：拖拽排序（跨页也允许）
        if let targetIndex = items.firstIndex(where: { $0.id == target.id }) {
            if let fromIndex = items.firstIndex(where: { $0.id == dragged.id }) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    items.move(
                        fromOffsets: IndexSet(integer: fromIndex),
                        toOffset: targetIndex > fromIndex ? targetIndex + 1 : targetIndex
                    )
                }
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    items.insert(dragged, at: targetIndex)
                }
            }
        }

        hoverTask?.cancel()
        hoverStartDate = nil
        isGroupMergeReady = false
        hoverTarget = target
        debugLogger.drag("reorder preview dragged=\(dragged.id) target=\(target.id) page=\(currentPage)")
    }

    func dragExited(target: LaunchPadItem) {
        if hoverTarget?.id == target.id {
            let elapsedMs = Int((Date().timeIntervalSince(hoverStartDate ?? Date())) * 1000)
            hoverTarget = nil
            isGroupMergeReady = false
            hoverTask?.cancel()
            hoverStartDate = nil
            debugLogger.drag("exit target=\(target.id) hovered=\(max(0, elapsedMs))ms")
        }
    }

    func performDrop(on target: LaunchPadItem) -> Bool {
        guard let dragged = draggedItem else { return false }

        if !isEditMode {
            defer {
                draggedItem = nil
                hoverTarget = nil
                isGroupMergeReady = false
                hoverTask?.cancel()
                hoverStartDate = nil
                dragSourcePage = nil
            }

            if let sourcePage = dragSourcePage,
               sourcePage != currentPage,
               sourcePage < pages.count {
                pages[sourcePage].removeAll { $0.id == dragged.id }
            }

            if !items.contains(where: { $0.id == dragged.id }) {
                if let targetIndex = items.firstIndex(where: { $0.id == target.id }) {
                    items.insert(dragged, at: targetIndex)
                } else {
                    items.append(dragged)
                }
            }

            persistCurrentPageToPages()
            layoutManager.save(pages: pages)
            debugLogger.drag("drop reorder dragged=\(dragged.id) target=\(target.id) page=\(currentPage)")
            return true
        }

        let hoverDuration = Date().timeIntervalSince(hoverStartDate ?? Date())
        let hoverMs = Int(hoverDuration * 1000)
        if !isGroupMergeReady,
           hoverTarget?.id == target.id,
           hoverDuration >= mergeHoverThreshold {
            isGroupMergeReady = true
            debugLogger.drag("promote merge-ready on drop target=\(target.id) hovered=\(hoverMs)ms")
        }

        debugLogger.drag(
            "drop dragged=\(dragged.id) target=\(target.id) mergeReady=\(isGroupMergeReady) hovered=\(max(0, hoverMs))ms"
        )

        defer {
            draggedItem = nil
            hoverTarget = nil
            isGroupMergeReady = false
            hoverTask?.cancel()
            hoverStartDate = nil
            dragSourcePage = nil
        }

        if isGroupMergeReady {
            return handleGroupMerge(dragged: dragged, target: target)
        } else {
            debugLogger.drag(
                "drop ignored: merge not ready target=\(target.id) hovered=\(max(0, hoverMs))ms threshold=\(Int(mergeHoverThreshold * 1000))ms"
            )
            saveLayout()
            return true
        }
    }

    /// 在空白区域松手：普通模式下如果跨页，落到当前页末尾
    func endDrag() {
        if !isEditMode,
           let dragged = draggedItem {
            if let sourcePage = dragSourcePage,
               sourcePage != currentPage,
               sourcePage < pages.count {
                pages[sourcePage].removeAll { $0.id == dragged.id }
            }
            if !items.contains(where: { $0.id == dragged.id }) {
                items.append(dragged)
            }
            persistCurrentPageToPages()
            layoutManager.save(pages: pages)
        }

        draggedItem = nil
        hoverTarget = nil
        isGroupMergeReady = false
        hoverTask?.cancel()
        hoverStartDate = nil
        dragSourcePage = nil
        debugLogger.drag("end drag without merge mode=\(isEditMode ? "grouping" : "reorder") page=\(currentPage)")
    }

    // MARK: - Group Merge

    private func handleGroupMerge(dragged: LaunchPadItem, target: LaunchPadItem) -> Bool {
        var appsToAdd: [AppInfo] = []
        switch dragged {
        case .app(let app): appsToAdd = [app]
        case .group(let group): appsToAdd = group.apps
        }
        guard !appsToAdd.isEmpty else {
            debugLogger.drag("merge failed: no apps to add, dragged=\(dragged.id)")
            return false
        }

        items.removeAll { $0.id == dragged.id }
        guard let targetIndex = items.firstIndex(where: { $0.id == target.id }) else {
            debugLogger.drag("merge failed: target not found after remove, target=\(target.id)")
            return false
        }

        withAnimation(.easeInOut(duration: 0.3)) {
            switch target {
            case .app(let targetApp):
                let group = AppGroup(name: "新建文件夹", apps: [targetApp] + appsToAdd)
                items[targetIndex] = .group(group)
                editingGroupId = group.id
                debugLogger.drag("merge result: app+\(appsToAdd.count) -> new group=\(group.id)")
            case .group(var targetGroup):
                targetGroup.apps.append(contentsOf: appsToAdd)
                items[targetIndex] = .group(targetGroup)
                debugLogger.drag("merge result: append \(appsToAdd.count) apps to group=\(targetGroup.id)")
            }
        }

        saveLayout()
        return true
    }

    // MARK: - Group Operations

    func renameGroup(id: String, newName: String) {
        guard let index = items.firstIndex(where: {
            if case .group(let g) = $0 { return g.id == id }
            return false
        }) else { return }
        if case .group(var group) = items[index] {
            group.name = newName.isEmpty ? "未命名" : newName
            items[index] = .group(group)
            saveLayout()
        }
    }

    func removeFromGroup(app: AppInfo, groupId: String) {
        guard let groupIndex = items.firstIndex(where: {
            if case .group(let g) = $0 { return g.id == groupId }
            return false
        }) else { return }

        if case .group(var group) = items[groupIndex] {
            group.apps.removeAll { $0.id == app.id }
            withAnimation(.easeInOut(duration: 0.3)) {
                if group.apps.isEmpty {
                    items.remove(at: groupIndex)
                    // 分组已空，清理展开状态
                    if expandedGroupId == groupId { expandedGroupId = nil }
                } else if group.apps.count == 1 {
                    items[groupIndex] = .app(group.apps[0])
                    // 分组被替换为单个应用，清理展开状态
                    if expandedGroupId == groupId { expandedGroupId = nil }
                } else {
                    items[groupIndex] = .group(group)
                }
                let insertIndex = min(groupIndex + 1, items.count)
                items.insert(.app(app), at: insertIndex)
            }
            saveLayout()
        }
    }

    func dissolveGroup(id: String) {
        guard let groupIndex = items.firstIndex(where: {
            if case .group(let g) = $0 { return g.id == id }
            return false
        }) else { return }

        if case .group(let group) = items[groupIndex] {
            withAnimation(.easeInOut(duration: 0.3)) {
                items.remove(at: groupIndex)
                items.insert(contentsOf: group.apps.map { .app($0) }, at: min(groupIndex, items.count))
            }
            expandedGroupId = nil
            saveLayout()
        }
    }

    // MARK: - Group Expand

    func requestExpandGroup(id: String) {
        guard !isEditMode else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            expandedGroupId = id
        }
    }

    func itemsForPage(_ page: Int) -> [LaunchPadItem] {
        if searchText.isEmpty {
            if page == currentPage {
                return items
            }
            guard page >= 0, page < pages.count else { return [] }
            return pages[page]
        }

        let safePage = max(0, page)
        let start = safePage * itemsPerPage
        let end = min(start + itemsPerPage, searchResults.count)
        guard start < searchResults.count else { return [] }
        return Array(searchResults[start..<end])
    }
}
