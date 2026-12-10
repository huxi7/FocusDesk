/**
 * [INPUT]: 依赖最近事项派生、控制器移除与撤销动作、分类标签与工作台卡片。
 * [OUTPUT]: 提供最近事项管理列表、清空确认与上次移除的撤销入口。
 * [POS]: 工作台分类页与隔离预览复用。撤销只作用于当前工作区。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct RecentItemsView: View {
    let controller: SessionController
    @ViewState private var lastRemoval = Set<UUID>()
    @ViewState private var confirmsClear = false

    var body: some View {
        let items = controller.snapshot.recentItems
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            HStack {
                Text("最近事项").font(FocusDesign.sectionTitle)
                Spacer()
                if !lastRemoval.isEmpty {
                    Button("撤销移除") {
                        if controller.perform({ try controller.undoRecentRemoval(lastRemoval) }) {
                            lastRemoval = []
                        }
                    }
                    .accessibilityIdentifier("recents.undo")
                }
                if !items.isEmpty {
                    Button("清空…") { confirmsClear = true }
                        .accessibilityIdentifier("recents.clear")
                }
            }
            Text("移除后保留专注记录和统计。在同一分类下再次开始该事项，它会重新出现。")
                .font(.callout).foregroundStyle(.secondary)
            FocusSurface {
                if items.isEmpty {
                    Text("暂无最近事项")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    LazyVStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                        ForEach(items) { item in
                            if item.id != items.first?.id { Divider() }
                            row(item)
                        }
                    }
                }
            }
        }
        .alert("清空最近事项？", isPresented: $confirmsClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { remove(Set(items.map(\.id))) }
        } message: {
            Text("将移除列表中的全部 \(items.count) 个事项，历史记录和统计会保留。")
        }
    }

    private func row(_ item: RecentItem) -> some View {
        let category = FocusPresentation.categoryName(item.id.categoryID, in: controller.snapshot)
        return HStack(spacing: FocusDesign.Space.group) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                Text(item.id.title).lineLimit(2).help(item.id.title)
                CategoryLabel(categoryID: item.id.categoryID, in: controller.snapshot)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("移除") { remove([item.id]) }
                .buttonStyle(.borderless)
                .accessibilityLabel("从最近事项移除 \(item.id.title)，\(category)")
        }
    }

    private func remove(_ keys: Set<RecentItem.Key>) {
        controller.perform {
            let removed = try controller.removeRecentItems(keys)
            if !removed.isEmpty { lastRemoval = removed }
        }
    }
}
