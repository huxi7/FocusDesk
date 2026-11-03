/**
 * [INPUT]: 依赖分类快照、ReviewFilter 与系统 Menu 内的 Picker。
 * [OUTPUT]: 提供同一按钮轮廓的分类菜单与窄栏图标入口。
 * [POS]: Menu 拥有工具栏按钮；Picker 只呈现菜单选项。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewCategoryPicker: View {
    let snapshot: WorkspaceSnapshot
    @Binding var selection: ReviewFilter

    var compact = false

    var body: some View {
        Menu {
            Picker("筛选分类", selection: $selection) {
                Text("全部分类").tag(ReviewFilter.all)
                Text("未分类").tag(ReviewFilter.uncategorized)
                ForEach(snapshot.categories) { category in
                    Text(category.name + (category.isArchived ? "（已归档）" : ""))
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
        .help("筛选分类：" + selectedTitle)
        .accessibilityLabel("筛选分类")
        .accessibilityValue(selectedTitle)
        .accessibilityIdentifier("review.category")
    }

    private var selectedTitle: String {
        switch selection {
        case .all: "全部分类"
        case .uncategorized: "未分类"
        case .category(let id): snapshot.categories.first { $0.id == id }?.name ?? "全部分类"
        }
    }
}
