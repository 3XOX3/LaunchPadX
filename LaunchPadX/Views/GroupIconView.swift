import SwiftUI

/// 分组图标视图
struct GroupIconView: View {
    let group: AppGroup
    @ObservedObject var viewModel: LaunchPadViewModel

    @State private var isHovering = false
    @State private var isPressed = false

    var body: some View {
        VStack(spacing: 6) {
            folderIcon
                .shadow(
                    color: .black.opacity(isHovering ? 0.45 : 0.25),
                    radius: isHovering ? 12 : 6,
                    y: isHovering ? 6 : 3
                )
                .scaleEffect(isPressed ? 0.85 : (isHovering && !viewModel.isEditMode ? 1.08 : 1.0))
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isPressed)
                .animation(.easeOut(duration: 0.2), value: isHovering)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.6), lineWidth: 2)
                        .opacity(isMergeTarget ? 1 : 0)
                        .animation(.easeInOut(duration: 0.2), value: isMergeTarget)
                )

            groupNameView
        }
        .frame(width: 136, height: 142)
        // 抖动效果（编辑模式）
        .jiggle(isActive: viewModel.isEditMode, seed: group.id.hashValue)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        // 点击展开/收起分组
        .onTapGestureIf(!viewModel.isEditMode) {
            isPressed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                isPressed = false
                if viewModel.expandedGroupId == group.id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        viewModel.expandedGroupId = nil
                    }
                } else {
                    viewModel.requestExpandGroup(id: group.id)
                }
            }
        }
        .contextMenu {
            Button("重命名") { viewModel.editingGroupId = group.id }
            Button("解散分组") { viewModel.dissolveGroup(id: group.id) }
        }
    }

    // MARK: - Folder Icon

    private var folderIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.white.opacity(isHovering ? 0.2 : 0.12))
                .frame(width: 82, height: 82)

            let displayApps = Array(group.apps.prefix(9))
            let colCount = displayApps.count <= 4 ? 2 : 3
            let iconSize: CGFloat = displayApps.count <= 4 ? 30 : 20

            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(iconSize), spacing: 3), count: colCount),
                spacing: 3
            ) {
                ForEach(displayApps) { app in
                    Image(nsImage: app.icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: iconSize, height: iconSize)
                        .clipShape(RoundedRectangle(cornerRadius: iconSize * 0.22, style: .continuous))
                }
            }
            .padding(8)
        }
    }

    // MARK: - Group Name

    private var groupNameView: some View {
        Group {
            if viewModel.editingGroupId == group.id {
                GroupNameTextField(name: group.name) { newName in
                    viewModel.renameGroup(id: group.id, newName: newName)
                    viewModel.editingGroupId = nil
                }
            } else {
                Text(group.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(width: 120, height: 32)
                    .opacity(0.9)
                    .onTapGesture(count: 2) {
                        viewModel.editingGroupId = group.id
                    }
            }
        }
    }

    private var isMergeTarget: Bool {
        viewModel.hoverTarget?.id == group.id && viewModel.isGroupMergeReady
    }
}

private extension View {
    @ViewBuilder
    func onTapGestureIf(_ enabled: Bool, perform action: @escaping () -> Void) -> some View {
        if enabled {
            self.onTapGesture(perform: action)
        } else {
            self
        }
    }
}

// MARK: - Group Name Text Field

struct GroupNameTextField: View {
    @State private var text: String
    let onCommit: (String) -> Void
    @FocusState private var isFocused: Bool

    init(name: String, onCommit: @escaping (String) -> Void) {
        self._text = State(initialValue: name)
        self.onCommit = onCommit
    }

    var body: some View {
        TextField("文件夹名称", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .frame(width: 120, height: 32)
            .padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.15)))
            .focused($isFocused)
            .onSubmit { onCommit(text) }
            .onAppear { isFocused = true }
    }
}
