/**
 * [INPUT]: 依赖 L10n、SessionController 的快照与分类动作、CategoryRows 与 CategoryUsage 的派生、
 *          SessionTimeView 的节流时钟、CategoryDot、FocusDesign 与 WorkbenchNavigation 的编辑保护。
 *          ViewState 复用系统 State。
 * [OUTPUT]: 提供工作台分类与最近事项的分段管理。
 * [POS]: Category 的唯一页面，只渲染 CategoryRows。累计投入在后台按 Stamp 派生，凭据不变不重算。
 *        活动行与归档行共用一个网格的列宽。弹层挂在时钟刷新点之外，计时状态切换不丢草稿。
 *        归档区默认收起；调用方可指定初始展开状态。删除只对没有记录的分类出现，控制器拒绝时错误显示在页面底部。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CategoryView: View {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    /// nil 表示首次派生尚未完成；此时累计以占位呈现，不显示虚假的零。
    @ViewState private var usage: CategoryUsage?
    @ViewState private var draft: CategoryDraft?
    /// 调用方可指定初始展开状态，离屏渲染据此呈现归档行。
    @ViewState var showArchived = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                switch navigation.categorySection {
                case .categories:
                    categories
                case .recentItems:
                    RecentItemsView(controller: controller).id(controller.workspace.replacementID)
                }
                if controller.errorMessage != nil {
                    ControllerErrorNotice(controller: controller)
                }
            }
            .frame(maxWidth: FocusDesign.pageWidth)
            .padding(FocusDesign.Space.page)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("category.content")
        .toolbar {
            ToolbarItem(id: "category.section", placement: .principal) {
                Picker(L10n.text("管理内容", "Manage"), selection: $navigation.categorySection) {
                    ForEach(CategorySection.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .disabled(draft != nil)
                .accessibilityIdentifier("category.section")
            }
        }
        .onChange(of: draft != nil, initial: true) { _, presented in
            navigation.isPagePresenting = presented
        }
        .sheet(item: $draft) { CategoryRecordEditor(controller: controller, draft: $0) }
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            titleRow
            // 时钟刷新点只包住卡片。计时状态切换会重建其内容，弹层与滚动位置留在外层。
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                FocusSurface {
                    list(CategoryRows(snapshot: controller.snapshot, usage: usage ?? CategoryUsage()))
                }
                .task(id: CategoryUsage.Stamp(snapshot: controller.snapshot, now: now)) {
                    let derived = await CategoryUsage.derive(snapshot: controller.snapshot, now: now)
                    if !Task.isCancelled { usage = derived }
                }
            }
        }
    }

    private var titleRow: some View {
        HStack {
            Text(L10n.text("分类", "Categories")).font(FocusDesign.sectionTitle)
            Spacer()
            Button(L10n.text("新建分类", "New category"), systemImage: "plus") {
                draft = CategoryDraft(newIn: controller.snapshot)
            }
            .disabled(controller.isRecovering)
            .accessibilityIdentifier("category.add")
        }
    }

    // MARK: - 列表

    @ViewBuilder
    private func list(_ rows: CategoryRows) -> some View {
        if rows.active.isEmpty && rows.archived.isEmpty {
            Text(L10n.text("暂无分类", "No categories yet")).font(.callout).foregroundStyle(.secondary)
        } else {
            // 归档行留在同一网格内，数字列与活动行对齐。分隔线上下各留 8 点。
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: FocusDesign.Space.group,
                 verticalSpacing: FocusDesign.Space.control) {
                if !rows.active.isEmpty || showArchived {
                    columnTitles
                    separator
                }
                if rows.active.isEmpty {
                    // 归档区收起时网格内没有数据行。这一行撑满卡片，分隔线与展开标题随之铺满。
                    Text(L10n.text("分类均已归档", "All categories are archived")).font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(Array(rows.active.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { separator }
                    gridRow(row)
                }
                if !rows.archived.isEmpty {
                    separator
                    // 展开区的内容是下方的网格行，这里只借用统一的展开标题。
                    // 网格以零宽度测量不参与列宽的单元；标题固定为单行，行高不随测量宽度膨胀。
                    DisclosureGroup(isExpanded: $showArchived) { EmptyView() } label: {
                        Text(L10n.text("已归档（\(rows.archived.count)）", "Archived (\(rows.archived.count))")).fixedSize()
                    }
                    .disclosureGroupStyle(RowDisclosureStyle())
                    .gridCellUnsizedAxes(.horizontal)
                    .accessibilityIdentifier("category.archived")
                    if showArchived {
                        ForEach(rows.archived) { row in
                            separator
                            gridRow(row)
                        }
                    }
                }
            }
        }
    }

    private var separator: some View {
        Divider().gridCellUnsizedAxes(.horizontal)
    }

    private var columnTitles: some View {
        GridRow {
            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
            Text(L10n.text("全部", "All time")).gridColumnAlignment(.trailing)
            Text(L10n.text("近 \(CategoryUsage.recentDays) 天", "Last \(CategoryUsage.recentDays) days")).gridColumnAlignment(.trailing)
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private func gridRow(_ row: CategoryRow) -> some View {
        GridRow {
            HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.control) {
                CategoryDot(token: row.category.colorToken)
                Text(row.category.name).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            duration(row.total)
            duration(row.recent)
            actions(row)
        }
    }

    private func duration(_ seconds: TimeInterval) -> some View {
        Text(FocusPresentation.shortDuration(seconds))
            .monospacedDigit()
            .redacted(reason: usage == nil ? .placeholder : [])
    }

    // MARK: - 行内动作

    private func actions(_ row: CategoryRow) -> some View {
        let category = row.category
        let archiveAction = category.isArchived ? L10n.text("恢复", "Restore") : L10n.text("归档", "Archive")
        return HStack(spacing: FocusDesign.Space.row) {
            Button(L10n.text("编辑", "Edit")) { draft = CategoryDraft(editing: category) }
                .accessibilityLabel(L10n.text("编辑分类 \(category.name)", "Edit category \(category.name)"))
                .accessibilityIdentifier("category.edit.\(category.id.uuidString)")
            Button(archiveAction) {
                _ = controller.perform { try controller.archiveCategory(id: category.id) }
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel(L10n.text("\(archiveAction)分类 \(category.name)", "\(archiveAction) category \(category.name)"))
            .accessibilityIdentifier("category.\(category.isArchived ? "restore" : "archive").\(category.id.uuidString)")
            if !row.hasRecords {
                // 空分类直接删除。控制器拒绝时，错误显示在页面底部。
                Button(L10n.text("删除", "Delete"), role: .destructive) {
                    _ = controller.perform { try controller.deleteCategory(id: category.id) }
                }
                .accessibilityLabel(L10n.text("删除分类 \(category.name)", "Delete category \(category.name)"))
                .accessibilityIdentifier("category.delete.\(category.id.uuidString)")
            }
        }
        .buttonStyle(.borderless)
        .disabled(controller.isRecovering)
    }
}
