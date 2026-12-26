/**
 * [INPUT]: 依赖 L10n、分类快照、ReviewFilter 的目标范围、系统 Menu 内的 Picker 与 CategoryMenuLabel 的色点选项。
 * [OUTPUT]: 提供分类与每日目标范围菜单、窄栏图标入口和筛选文案。
 * [POS]: Menu 拥有工具栏按钮。Picker 只呈现选项。集合选项只显示名称。
 *        工具栏按钮只显示当前名称，宽度测量不受色点影响。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewCategoryPicker: View {
    let snapshot: WorkspaceSnapshot
    @Binding var selection: ReviewFilter

    var compact = false

    var body: some View {
        let selectedTitle = selection.validated(in: snapshot).title(in: snapshot)
        Menu {
            Picker(L10n.text("筛选分类", "Filter by category"), selection: Binding(
                get: { selection.validated(in: snapshot) }, set: { selection = $0 }
            )) {
                Text(L10n.text("全部分类", "All categories")).tag(ReviewFilter.all)
                if FocusYardstick(snapshot).activeCategoryIDs != nil {
                    Text(ReviewFilter.goalTitle).tag(ReviewFilter.dailyGoal)
                }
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
}

extension ReviewFilter {
    static var goalTitle: String { L10n.text("计入每日目标", "Goal categories") }

    func title(in snapshot: WorkspaceSnapshot) -> String {
        switch self {
        case .all: L10n.text("全部分类", "All categories")
        case .dailyGoal: Self.goalTitle
        case .uncategorized: L10n.text("未分类", "Uncategorized")
        case .category(let id): snapshot.categories.first { $0.id == id }?.name ?? L10n.text("全部分类", "All categories")
        }
    }

    var emptyDayTitle: String {
        switch self {
        case .all: L10n.text("当天暂无记录", "No records for this day")
        case .dailyGoal: L10n.text("当天暂无计入每日目标的记录", "No records count toward your goal for this day")
        case .category, .uncategorized: L10n.text("当前分类下暂无记录", "No records in this category")
        }
    }
}
