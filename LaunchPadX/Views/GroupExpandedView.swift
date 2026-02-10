import SwiftUI

/// 分组展开后的浮层视图
struct GroupExpandedView: View {
    let group: AppGroup
    @ObservedObject var viewModel: LaunchPadViewModel

    /// 展开后短暂禁止点击应用图标，防止展开动画中鼠标恰好在应用图标上导致误触启动
    @State private var isIconInteractive: Bool = false

    var body: some View {
        VStack(spacing: 20) {
            // 分组名称（可编辑）
            groupTitle

            // 应用网格 — 图标尺寸与桌面一致
            let colCount = min(max(group.apps.count, 2), 4)
            let columns = Array(
                repeating: GridItem(.fixed(120), spacing: 16),
                count: colCount
            )

            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(group.apps) { app in
                    expandedAppIcon(app)
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThickMaterial)
                .environment(\.colorScheme, .dark)
                .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
        )
        .frame(maxWidth: 620)
        .onAppear {
            isIconInteractive = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                isIconInteractive = true
            }
        }
        .onDisappear {
            isIconInteractive = false
        }
    }

    // MARK: - Title

    private var groupTitle: some View {
        Group {
            if viewModel.editingGroupId == group.id {
                GroupNameTextField(
                    name: group.name,
                    onCommit: { newName in
                        viewModel.renameGroup(id: group.id, newName: newName)
                        viewModel.editingGroupId = nil
                    }
                )
                .frame(width: 200)
            } else {
                Text(group.name)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .onTapGesture(count: 2) {
                        viewModel.editingGroupId = group.id
                    }
            }
        }
    }

    // MARK: - App Icon in Expanded View（与桌面图标尺寸一致）

    private func expandedAppIcon(_ app: AppInfo) -> some View {
        VStack(spacing: 6) {
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 82, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 3)

            Text(app.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 110, height: 34)
        }
        .frame(width: 120, height: 128)
        .contentShape(Rectangle())
        .onTapGesture {
            // 保护期内忽略点击，防止展开瞬间误触
            guard isIconInteractive else { return }
            viewModel.launchApp(app)
        }
        .contextMenu {
            Button("从分组中移出") {
                viewModel.removeFromGroup(app: app, groupId: group.id)
            }
        }
    }
}
