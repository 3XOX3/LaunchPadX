import SwiftUI
import AppKit

/// 启动台主界面
struct LaunchPadView: View {
    @ObservedObject var viewModel: LaunchPadViewModel
    var onDismiss: () -> Void
    @State private var itemFrames: [String: CGRect] = [:]
    @State private var itemGlobalFrames: [String: CGRect] = [:]
    @State private var dragLocation: CGPoint?
    @State private var lastLoggedTargetId: String?
    @State private var lastDropCandidateId: String?
    @State private var gridSize: CGSize = .zero
    @State private var autoPageDirection: Int?
    @State private var autoPageTask: Task<Void, Never>?
    @State private var dragRecoveryTask: Task<Void, Never>?
    @State private var dragStableGridIdentity: String?
    @State private var edgeFlipArmed: Bool = true
    @State private var suppressBackgroundSwipeUntil: Date = .distantPast
    @State private var isPageSwipeActive: Bool = false
    @State private var pageSwipeBasePage: Int?
    @State private var pageSwipeTranslation: CGFloat = 0
    @State private var pageSwipeSettleTask: Task<Void, Never>?
    @State private var backgroundSwipeStartAccepted: Bool?
    @State private var expandedAnchorGroupId: String?
    @State private var expandedAnchorPoint: CGPoint?

    private let gridCoordinateSpace = "LaunchPadGrid"
    private let debugLogger = DebugLogger.shared
    private let edgeFlipThreshold: CGFloat = 76

    var body: some View {
        ZStack {
            backgroundLayer

            VStack(spacing: 0) {
                if viewModel.isEditMode {
                    editModeHint
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                Spacer().frame(height: viewModel.isEditMode ? 20 : 60)

                if !viewModel.isEditMode {
                    SearchBarView(searchText: $viewModel.searchText)
                        .padding(.bottom, 40)
                        .transition(.opacity)
                }

                pagedGridLayer

                Spacer()

                pageIndicator
            }
            .animation(.easeInOut(duration: 0.25), value: viewModel.isEditMode)

            expandedGroupOverlay
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onExitCommand {
            if viewModel.isEditMode {
                viewModel.exitEditMode()
            } else if viewModel.expandedGroupId != nil {
                viewModel.expandedGroupId = nil
            } else {
                onDismiss()
            }
        }
        .onChange(of: viewModel.searchText) { _, _ in
            viewModel.currentPage = 0
        }
        .onChange(of: viewModel.draggedItem?.id) { _, newDragId in
            if newDragId == nil {
                dragRecoveryTask?.cancel()
                dragRecoveryTask = nil
                dragStableGridIdentity = nil
            } else {
                // Freeze to the current page identity so starting drag does not rebuild the grid.
                dragStableGridIdentity = "page-\(viewModel.currentPage)-\(viewModel.searchText)"
                isPageSwipeActive = false
                pageSwipeBasePage = nil
                pageSwipeTranslation = 0
                backgroundSwipeStartAccepted = nil
                startDragRecoveryWatchdog()
            }
        }
        .onChange(of: viewModel.expandedGroupId) { _, newId in
            if let newId, let frame = itemGlobalFrames[newId] {
                expandedAnchorGroupId = newId
                expandedAnchorPoint = CGPoint(x: frame.midX, y: frame.midY)
            } else if newId == nil {
                expandedAnchorGroupId = nil
                expandedAnchorPoint = nil
            }
        }
        .onDisappear {
            stopAutoPageFlip()
            dragRecoveryTask?.cancel()
            dragRecoveryTask = nil
            pageSwipeSettleTask?.cancel()
            pageSwipeSettleTask = nil
            expandedAnchorGroupId = nil
            expandedAnchorPoint = nil
        }
    }

    // MARK: - Edit Mode Hint

    private var editModeHint: some View {
        Text("编组模式：拖到另一图标上停留即可建组 · 不可调整图标顺序 · 点击空白处退出")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(0.7))
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(Capsule().fill(.white.opacity(0.1)))
            .padding(.top, 20)
    }

    // MARK: - Background

    private var backgroundLayer: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
            Color.black.opacity(0.35)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
            if viewModel.isEditMode {
                viewModel.exitEditMode()
            } else if viewModel.expandedGroupId != nil {
                viewModel.expandedGroupId = nil
            } else {
                onDismiss()
            }
        }
        // Attach page-swipe gesture only to the background layer so icon drag is never intercepted.
        .simultaneousGesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .onChanged(handleBackgroundSwipeChanged(_:))
                .onEnded(handleBackgroundSwipeEnded(_:))
        )
        .highPriorityGesture(
            LongPressGesture(minimumDuration: 0.8)
                .onEnded { _ in
                    guard !viewModel.isEditMode,
                          viewModel.draggedItem == nil,
                          viewModel.expandedGroupId == nil,
                          !isPageSwipeActive
                    else { return }
                    viewModel.enterEditMode()
                }
        )
    }

    // MARK: - App Grid

    private var appGrid: some View {
        let columns = Array(
            repeating: GridItem(.fixed(viewModel.itemSlotWidth), spacing: viewModel.gridHorizontalSpacing),
            count: viewModel.gridColumns
        )

        return ZStack(alignment: .topLeading) {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(viewModel.currentPageItems) { item in
                    gridItemView(for: item)
                        .background(
                            GeometryReader { proxy in
                                Color.clear
                                    .preference(
                                        key: GridItemFramePreferenceKey.self,
                                        value: [item.id: proxy.frame(in: .named(gridCoordinateSpace))]
                                    )
                                    .preference(
                                        key: GlobalGridItemFramePreferenceKey.self,
                                        value: [item.id: proxy.frame(in: .global)]
                                    )
                            }
                        )
                        .opacity(viewModel.draggedItem?.id == item.id ? 0.18 : 1.0)
                }
            }

            if let draggedItem = viewModel.draggedItem, let dragLocation {
                DragLiftPreview(item: draggedItem)
                    .position(x: dragLocation.x, y: dragLocation.y - 8)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: gridCoordinateSpace)
        .onPreferenceChange(GridItemFramePreferenceKey.self) { frames in
            itemFrames = frames
        }
        .onPreferenceChange(GlobalGridItemFramePreferenceKey.self) { frames in
            itemGlobalFrames = frames
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { gridSize = proxy.size }
                    .onChange(of: proxy.size) { _, newSize in
                        gridSize = newSize
                    }
            }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named(gridCoordinateSpace))
                .onChanged(handleGridDragChanged(_:))
                .onEnded(handleGridDragEnded(_:))
        )
        .padding(.horizontal, viewModel.pageHorizontalPadding)
        .animation(.easeInOut(duration: 0.25), value: viewModel.currentPage)
        .animation(.easeInOut(duration: 0.2), value: viewModel.items.map(\.id))
    }

    private func passiveGrid(items: [LaunchPadItem]) -> some View {
        let columns = Array(
            repeating: GridItem(.fixed(viewModel.itemSlotWidth), spacing: viewModel.gridHorizontalSpacing),
            count: viewModel.gridColumns
        )

        return LazyVGrid(columns: columns, spacing: 20) {
            ForEach(items) { item in
                gridItemView(for: item)
            }
        }
        .padding(.horizontal, viewModel.pageHorizontalPadding)
    }

    private var pagedGridLayer: some View {
        ZStack {
            if isPageSwipeActive, viewModel.draggedItem == nil {
                interactiveSwipePages
            } else {
                appGrid
                    .id(pagedGridIdentity)
                    .transition(viewModel.draggedItem == nil ? pageTransition : .identity)
            }
        }
        .animation(.easeInOut(duration: 0.28), value: viewModel.currentPage)
    }

    @ViewBuilder
    private var interactiveSwipePages: some View {
        let base = pageSwipeBasePage ?? viewModel.currentPage
        let width = max(1, gridSize.width)
        let hasPrevious = base > 0
        let hasNext = base < (viewModel.totalPages - 1)

        ZStack(alignment: .topLeading) {
            if pageSwipeTranslation > 0, hasPrevious {
                passiveGrid(items: viewModel.itemsForPage(base - 1))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .offset(x: pageSwipeTranslation - width)
            }

            passiveGrid(items: viewModel.itemsForPage(base))
                .frame(maxHeight: .infinity, alignment: .top)
                .offset(x: pageSwipeTranslation)

            if pageSwipeTranslation < 0, hasNext {
                passiveGrid(items: viewModel.itemsForPage(base + 1))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .offset(x: pageSwipeTranslation + width)
            }
        }
        .clipped()
    }

    private var pagedGridIdentity: String {
        if viewModel.draggedItem != nil {
            // Keep view identity stable while dragging so gesture/preview state isn't reset on page flip.
            return dragStableGridIdentity ?? "page-\(viewModel.currentPage)-\(viewModel.searchText)"
        }
        return "page-\(viewModel.currentPage)-\(viewModel.searchText)"
    }

    private var pageTransition: AnyTransition {
        let forward = viewModel.pageTransitionDirection >= 0
        return .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    @ViewBuilder
    private func gridItemView(for item: LaunchPadItem) -> some View {
        Group {
            switch item {
            case .app(let app):
                AppIconView(
                    app: app,
                    isEditMode: viewModel.isEditMode,
                    isMergeTarget: isMergeTarget(item),
                    onTap: { viewModel.launchApp(app) }
                )
            case .group(let group):
                GroupIconView(group: group, viewModel: viewModel)
            }
        }
        // 长按图标进入编组模式（和 iOS Launchpad 一致）
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.8)
                .onEnded { _ in
                    guard !viewModel.isEditMode,
                          viewModel.draggedItem == nil,
                          viewModel.expandedGroupId == nil,
                          !isPageSwipeActive
                    else { return }
                    viewModel.enterEditMode()
                }
        )
    }

    private func isMergeTarget(_ item: LaunchPadItem) -> Bool {
        viewModel.hoverTarget?.id == item.id && viewModel.isGroupMergeReady
    }

    // MARK: - Page Indicator

    @ViewBuilder
    private var pageIndicator: some View {
        if viewModel.totalPages > 1 {
            HStack(spacing: 10) {
                ForEach(0..<viewModel.totalPages, id: \.self) { page in
                    Circle()
                        .fill(page == viewModel.currentPage ? Color.white : Color.white.opacity(0.35))
                        .frame(width: 8, height: 8)
                        .scaleEffect(page == viewModel.currentPage ? 1.2 : 1.0)
                        .animation(.easeInOut(duration: 0.2), value: viewModel.currentPage)
                        .onTapGesture {
                            viewModel.goToPage(page)
                        }
                }
            }
            .padding(.bottom, 30)
        }
    }

    // MARK: - Expanded Group Overlay

    @ViewBuilder
    private var expandedGroupOverlay: some View {
        if let expandedId = viewModel.expandedGroupId,
           let group = findGroup(id: expandedId) {
            ZStack {
                Color.black.opacity(0.25)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.2)) {
                            viewModel.expandedGroupId = nil
                        }
                    }
                if let anchor = resolvedExpandedAnchor(for: expandedId) {
                    GroupExpandedView(group: group, viewModel: viewModel)
                        .position(anchor)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                } else {
                    GroupExpandedView(group: group, viewModel: viewModel)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .transition(.opacity)
        }
    }

    private func findGroup(id: String) -> AppGroup? {
        viewModel.items.compactMap(\.groupInfo).first { $0.id == id }
    }

    private func handleGridDragChanged(_ value: DragGesture.Value) {
        guard viewModel.expandedGroupId == nil, viewModel.searchText.isEmpty else { return }

        if viewModel.draggedItem == nil,
           let source = itemAtGridPoint(value.startLocation, expandedBy: 16) {
            viewModel.startDrag(item: source)
            dragLocation = value.location
            lastDropCandidateId = nil
            suppressBackgroundSwipeUntil = Date().addingTimeInterval(1.0)
            edgeFlipArmed = true
            debugLogger.drag(
                "gesture start source=\(source.id) at=(\(Int(value.startLocation.x)),\(Int(value.startLocation.y)))"
            )
        } else if viewModel.draggedItem != nil {
            dragLocation = value.location
            suppressBackgroundSwipeUntil = Date().addingTimeInterval(1.0)
        }

        guard let dragged = viewModel.draggedItem else { return }
        updateAutoPageFlip(for: value.location)

        // 编组模式下：merge-ready 之后优先锁定当前目标，降低抖动导致的失败。
        if viewModel.isEditMode,
           viewModel.isGroupMergeReady,
           let lockedTarget = viewModel.hoverTarget,
           lockedTarget.id != dragged.id,
           itemAtGridPoint(value.location, expandedBy: 46)?.id == lockedTarget.id {
            return
        }

        let hitExpand: CGFloat = viewModel.isEditMode ? 20 : 12
        if let target = itemAtGridPoint(value.location, expandedBy: hitExpand), target.id != dragged.id {
            if lastLoggedTargetId != target.id {
                debugLogger.drag(
                    "gesture hover target=\(target.id) at=(\(Int(value.location.x)),\(Int(value.location.y)))"
                )
                lastLoggedTargetId = target.id
            }
            lastDropCandidateId = target.id
            viewModel.dragEntered(target: target)
        } else if let currentHover = viewModel.hoverTarget {
            // Keep hover sticky near the target so tiny mouse jitter doesn't cancel merge timer.
            let stickyExpand: CGFloat = viewModel.isEditMode
                ? (viewModel.isGroupMergeReady ? 46 : 34)
                : 30
            if itemAtGridPoint(value.location, expandedBy: stickyExpand)?.id != currentHover.id {
                viewModel.dragExited(target: currentHover)
                lastLoggedTargetId = nil
            }
        }
    }

    private func handleGridDragEnded(_ value: DragGesture.Value) {
        guard let dragged = viewModel.draggedItem else { return }
        defer {
            stopAutoPageFlip()
            withAnimation(.spring(response: 0.2, dampingFraction: 0.8)) {
                dragLocation = nil
            }
            suppressBackgroundSwipeUntil = Date().addingTimeInterval(0.45)
            lastLoggedTargetId = nil
            lastDropCandidateId = nil
        }

        let dropHitExpand: CGFloat = viewModel.isEditMode ? 22 : 24
        if let target = itemAtGridPoint(value.location, expandedBy: dropHitExpand), target.id != dragged.id {
            debugLogger.drag("gesture drop target=\(target.id)")
            _ = viewModel.performDrop(on: target)
            return
        }

        if let hoverTarget = viewModel.hoverTarget, hoverTarget.id != dragged.id {
            debugLogger.drag("gesture drop fallback hover-target=\(hoverTarget.id)")
            _ = viewModel.performDrop(on: hoverTarget)
        } else if let candidateId = lastDropCandidateId,
                  let candidate = itemById(candidateId),
                  candidate.id != dragged.id,
                  isPointNearItem(value.location, itemId: candidate.id, margin: 64) {
            debugLogger.drag("gesture drop fallback last-candidate=\(candidate.id)")
            _ = viewModel.performDrop(on: candidate)
        } else {
            debugLogger.drag("gesture drop with no target dragged=\(dragged.id)")
            viewModel.endDrag()
        }
    }

    private func updateAutoPageFlip(for location: CGPoint) {
        guard viewModel.draggedItem != nil, gridSize.width > 0 else {
            stopAutoPageFlip()
            return
        }

        let direction: Int?
        if location.x < edgeFlipThreshold {
            direction = -1
        } else if location.x > (gridSize.width - edgeFlipThreshold) {
            direction = 1
        } else {
            direction = nil
        }

        // 离开边缘后重新武装，防止边缘抖动导致的连续来回翻页。
        let resetBand: CGFloat = edgeFlipThreshold + 40
        if location.x > resetBand && location.x < (gridSize.width - resetBand) {
            edgeFlipArmed = true
        }

        if autoPageDirection == direction && autoPageTask != nil {
            return
        }

        autoPageTask?.cancel()
        autoPageTask = nil
        autoPageDirection = direction

        guard let direction else { return }
        guard edgeFlipArmed else { return }

        autoPageTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(330))
            guard !Task.isCancelled else { return }
            guard viewModel.draggedItem != nil else { return }
            guard autoPageDirection == direction else { return }
            guard edgeFlipArmed else { return }

            let oldPage = viewModel.currentPage
            if direction < 0 {
                viewModel.previousPage()
            } else {
                viewModel.nextPage(allowCreate: viewModel.draggedItem != nil && !viewModel.isEditMode)
            }

            if viewModel.currentPage != oldPage {
                edgeFlipArmed = false
                if let hover = viewModel.hoverTarget {
                    viewModel.dragExited(target: hover)
                }
                debugLogger.drag("auto page flip \(oldPage) -> \(viewModel.currentPage)")
            }
        }
    }

    private func stopAutoPageFlip() {
        autoPageTask?.cancel()
        autoPageTask = nil
        autoPageDirection = nil
        edgeFlipArmed = true
    }

    private func itemAtGridPoint(_ point: CGPoint, expandedBy: CGFloat = 0) -> LaunchPadItem? {
        for item in viewModel.currentPageItems {
            guard let frame = itemFrames[item.id] else { continue }
            let hitFrame = frame.insetBy(dx: -expandedBy, dy: -expandedBy)
            if hitFrame.contains(point) {
                return item
            }
        }
        return nil
    }

    private func itemById(_ id: String) -> LaunchPadItem? {
        viewModel.currentPageItems.first { $0.id == id }
    }

    private func isPointNearItem(_ point: CGPoint, itemId: String, margin: CGFloat) -> Bool {
        guard let frame = itemFrames[itemId] else { return false }
        return frame.insetBy(dx: -margin, dy: -margin).contains(point)
    }

    private var isBackgroundSwipeSuppressed: Bool {
        viewModel.draggedItem != nil || Date() < suppressBackgroundSwipeUntil
    }

    private func handleBackgroundSwipeChanged(_ value: DragGesture.Value) {
        guard !viewModel.isEditMode,
              !isBackgroundSwipeSuppressed,
              viewModel.expandedGroupId == nil,
              viewModel.searchText.isEmpty
        else { return }

        if backgroundSwipeStartAccepted == nil {
            backgroundSwipeStartAccepted = !isPointOnAnyIconGlobal(value.startLocation)
        }
        guard backgroundSwipeStartAccepted == true else { return }

        pageSwipeSettleTask?.cancel()

        let horizontal = abs(value.translation.width)
        let vertical = abs(value.translation.height)
        if !isPageSwipeActive {
            guard horizontal > 14, horizontal > vertical * 1.15 else { return }
        }

        let basePage = pageSwipeBasePage ?? viewModel.currentPage
        let hasPrevious = basePage > 0
        let hasNext = basePage < (viewModel.totalPages - 1)

        var translation = value.translation.width
        if (translation > 0 && !hasPrevious) || (translation < 0 && !hasNext) {
            // Boundary damping so edge pages feel elastic instead of hard-blocking.
            translation *= 0.28
        }

        if !isPageSwipeActive {
            pageSwipeBasePage = viewModel.currentPage
            isPageSwipeActive = true
        }

        pageSwipeTranslation = translation
    }

    private func handleBackgroundSwipeEnded(_ value: DragGesture.Value) {
        guard backgroundSwipeStartAccepted == true else {
            backgroundSwipeStartAccepted = nil
            return
        }

        guard isPageSwipeActive else {
            backgroundSwipeStartAccepted = nil
            return
        }

        let basePage = pageSwipeBasePage ?? viewModel.currentPage
        let width = max(1, gridSize.width)
        let threshold = width * 0.22
        let effectiveTranslation: CGFloat = {
            if abs(value.predictedEndTranslation.width) > abs(pageSwipeTranslation) {
                return value.predictedEndTranslation.width
            }
            return pageSwipeTranslation
        }()

        let hasPrevious = basePage > 0
        let hasNext = basePage < (viewModel.totalPages - 1)
        var targetPage = basePage

        if effectiveTranslation <= -threshold, hasNext {
            targetPage = basePage + 1
        } else if effectiveTranslation >= threshold, hasPrevious {
            targetPage = basePage - 1
        }

        let targetOffset: CGFloat = {
            if targetPage == basePage { return 0 }
            return targetPage > basePage ? -width : width
        }()

        withAnimation(.interactiveSpring(response: 0.24, dampingFraction: 0.9)) {
            pageSwipeTranslation = targetOffset
        }

        pageSwipeSettleTask?.cancel()
        pageSwipeSettleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(170))
            guard !Task.isCancelled else { return }

            if targetPage != basePage {
                debugLogger.drag("background swipe settle \(basePage) -> \(targetPage)")
                // 不使用动画切页，因为交互式滑动已经把页面滑到位了
                viewModel.goToPage(targetPage, animated: false)
            }

            // 用 Transaction 禁用动画，避免从 interactiveSwipePages 切回 appGrid 时的弹跳
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isPageSwipeActive = false
                pageSwipeBasePage = nil
                pageSwipeTranslation = 0
                backgroundSwipeStartAccepted = nil
            }
        }
    }

    private func startDragRecoveryWatchdog() {
        dragRecoveryTask?.cancel()
        dragRecoveryTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                guard viewModel.draggedItem != nil else { return }

                // 鼠标已经松开但拖拽状态仍在，说明手势链路中断，强制恢复。
                if NSEvent.pressedMouseButtons == 0 {
                    debugLogger.drag("recover: watchdog ended stuck drag")
                    viewModel.endDrag()
                    return
                }
            }
        }
    }

    private func resolvedExpandedAnchor(for groupId: String) -> CGPoint? {
        let live: CGPoint? = itemGlobalFrames[groupId].map { CGPoint(x: $0.midX, y: $0.midY) }
        let raw = (expandedAnchorGroupId == groupId ? expandedAnchorPoint : nil) ?? live
        guard let raw else { return nil }

        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let halfWidth: CGFloat = 340
        let halfHeight: CGFloat = 240
        let safeInset: CGFloat = 24

        let minX = screen.minX + halfWidth + safeInset
        let maxX = screen.maxX - halfWidth - safeInset
        let minY = screen.minY + halfHeight + safeInset
        let maxY = screen.maxY - halfHeight - safeInset

        return CGPoint(
            x: min(max(raw.x, minX), maxX),
            y: min(max(raw.y, minY), maxY)
        )
    }

    private func isPointOnAnyIconGlobal(_ point: CGPoint) -> Bool {
        for frame in itemGlobalFrames.values {
            if frame.insetBy(dx: -8, dy: -8).contains(point) {
                return true
            }
        }
        return false
    }
}

private struct GridItemFramePreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct GlobalGridItemFramePreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct DragLiftPreview: View {
    let item: LaunchPadItem

    var body: some View {
        VStack(spacing: 6) {
            previewIcon
            previewTitle
        }
        .frame(width: 136, height: 142)
        .scaleEffect(0.84)
        .shadow(color: .black.opacity(0.45), radius: 16, y: 10)
    }

    @ViewBuilder
    private var previewIcon: some View {
        switch item {
        case .app(let app):
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 82, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        case .group(let group):
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.white.opacity(0.18))
                    .frame(width: 82, height: 82)
                let displayApps = Array(group.apps.prefix(4))
                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(30), spacing: 4), count: 2),
                    spacing: 3
                ) {
                    ForEach(displayApps) { app in
                        Image(nsImage: app.icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 30, height: 30)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
            }
        }
    }

    private var previewTitle: some View {
        Text(titleText)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.95))
            .lineLimit(1)
            .frame(width: 120)
    }

    private var titleText: String {
        switch item {
        case .app(let app): return app.name
        case .group(let group): return group.name
        }
    }
}
