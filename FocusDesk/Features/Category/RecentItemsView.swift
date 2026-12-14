/**
 * [INPUT]: 依赖 L10n、最近事项派生、控制器移除与撤销动作、分类标签与工作台卡片。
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
                Text(L10n.text("最近事项", "Recent tasks")).font(FocusDesign.sectionTitle)
                Spacer()
                if !lastRemoval.isEmpty {
                    Button(L10n.text("撤销移除", "Undo removal")) {
                        if controller.perform({ try controller.undoRecentRemoval(lastRemoval) }) {
                            lastRemoval = []
                        }
                    }
                    .accessibilityIdentifier("recents.undo")
                }
                if !items.isEmpty {
                    Button(L10n.text("清空…", "Clear…")) { confirmsClear = true }
                        .accessibilityIdentifier("recents.clear")
                }
            }
            Text(L10n.text("移除后保留专注记录和统计。在同一分类下再次开始该事项，它会重新出现。", "Removing a task keeps its records and stats. Start it again in the same category to bring it back."))
                .font(.callout).foregroundStyle(.secondary)
            FocusSurface {
                if items.isEmpty {
                    Text(L10n.text("暂无最近事项", "No recent tasks"))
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
        .alert(L10n.text("清空最近事项？", "Clear recent tasks?"), isPresented: $confirmsClear) {
            Button(L10n.text("取消", "Cancel"), role: .cancel) {}
            Button(L10n.text("清空", "Clear"), role: .destructive) { remove(Set(items.map(\.id))) }
        } message: {
            Text(L10n.text("将移除列表中的全部 \(items.count) 个事项，历史记录和统计会保留。",
                           items.count == 1
                            ? "This removes the task from the list. Your records and stats will stay intact."
                            : "This removes all \(items.count) tasks from the list. Your records and stats will stay intact."))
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
            Button(L10n.text("移除", "Remove")) { remove([item.id]) }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.text("从最近事项移除 \(item.id.title)，\(category)", "Remove \(item.id.title) (\(category)) from recent tasks"))
        }
    }

    private func remove(_ keys: Set<RecentItem.Key>) {
        controller.perform {
            let removed = try controller.removeRecentItems(keys)
            if !removed.isEmpty { lastRemoval = removed }
        }
    }
}
