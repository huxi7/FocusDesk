/**
 * [INPUT]: L10n、依赖分类快照、ReviewFilter、系统 Menu 内的 Picker 与 CategoryMenuLabel 的色点选项。
 * [OUTPUT]: 提供同一按钮轮廓的分类菜单与窄栏图标入口；分类选项前带色点。
 * [POS]: Menu 拥有工具栏按钮；Picker 只呈现菜单选项。“全部分类”不是分类，不带色点。
 *        工具栏按钮只显示当前名称，宽度测量不受色点影响。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewCategoryPicker: View {
    let snapshot: WorkspaceSnapshot
    @Binding var selection: ReviewFilter

    var compact = false

    var body: some View {
        Menu {
            Picker(L10n.text("筛选分类", "Filter by category"), selection: $selection) {
                Text(L10n.text("全部分类", "All categories")).tag(ReviewFilter.all)
                CategoryMenuLabel(L10n.text("未分类", "Uncategorized"), token: nil).tag(ReviewFilter.uncategorized)
                ForEach(snapshot.categories) { category in
                    CategoryMenuLabel(category.name + (category.isArchived ? L10n.text("（已归档）", " (archived)") : ""), token: category.colorToken)
                        .tag(ReviewFilter.category(category.id))
                }
            }
            .pickerStyle(.inline)
        } label: {
            if compact {
                Image(systemName: "line.3.horizontal.decrease")
            } else {
                Text(selectedTitle).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: 112)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .menuStyle(.button)
        .help(L10n.text("筛选分类：", "Filter by category: ") + selectedTitle)
        .accessibilityLabel(L10n.text("筛选分类", "Filter by category"))
        .accessibilityValue(selectedTitle)
        .accessibilityIdentifier("review.category")
    }

    private var selectedTitle: String {
        switch selection {
        case .all: L10n.text("全部分类", "All categories")
        case .uncategorized: L10n.text("未分类", "Uncategorized")
        case .category(let id): snapshot.categories.first { $0.id == id }?.name ?? L10n.text("全部分类", "All categories")
        }
    }
}
