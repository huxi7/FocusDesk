/**
 * [INPUT]: 依赖 L10n、AppLanguage、分类汇总、聚合事项、片段成员关系、DayBoundary、日期定位回调与 CategoryColor 的分类色。
 * [OUTPUT]: 提供分类占比与事项展开明细；首尾不叠加卡片边距。
 *           分类行带色点，占比条使用分类色；事项行以所属分类的色点开头。
 * [POS]: 局部观察宽度，避免重算概览统计；汇总行展开来源，日期进入原记录。
 *        事项色点的分类名由同页分类分配给出，悬停显示分类名。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewDistribution: View {
    let summary: ReviewSummary
    let insights: ReviewInsights
    let snapshot: WorkspaceSnapshot
    let select: (UUID, Date) -> Void
    @ViewState private var wide = false
    @ViewState private var expandedTasks: Set<UUID> = []

    private var zone: TimeZone { FocusPresentation.timeZone(for: snapshot) }

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: FocusDesign.Space.section)) : AnyLayout(VStackLayout(spacing: FocusDesign.Space.section))
        layout {
            GroupBox {
                VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                    if summary.categories.isEmpty { empty }
                    ForEach(summary.categories) { category in
                        VStack(spacing: FocusDesign.Space.control) {
                            HStack(alignment: .firstTextBaseline) {
                                let name = category.categoryID == nil ? FocusPresentation.categoryName(nil, in: snapshot) : category.name
                                CategoryLabel(name, token: token(category.categoryID))
                                    .lineLimit(2).help(name)
                                Spacer(minLength: 8)
                                Text(FocusPresentation.shortDuration(category.duration)).monospacedDigit().fixedSize()
                                Text(proportion(category.duration)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                            }.font(.callout)
                            ProgressView(value: summary.total > 0 ? category.duration / summary.total : 0)
                                .tint(CategoryColor.color(for: token(category.categoryID)))
                                .controlSize(.small).accessibilityHidden(true)
                        }.accessibilityElement(children: .combine)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text(L10n.text("分类分配", "Time by category")).font(.headline) }
            GroupBox {
                VStack(alignment: .leading, spacing: 0) {
                    if insights.tasks.isEmpty { empty }
                    ForEach(Array(insights.tasks.prefix(5).enumerated()), id: \.element.id) { index, task in
                        if index > 0 { Divider() }
                        taskRow(task, isFirst: index == 0, isLast: index == min(5, insights.tasks.count) - 1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(L10n.text("事项投入", "Time by task")).font(.headline)
                    Spacer(minLength: 4)
                    Text(taskCountLabel).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("review.taskCount")
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 800 - 2 * FocusDesign.Space.page } action: { wide = $0 }
    }

    private var taskCountLabel: String {
        let count = insights.tasks.count
        if count > 5 {
            return L10n.text("前 5 项 · 共 \(count) 项", "Top 5 of \(count)")
        }
        return L10n.text("共 \(count) 项", count == 1 ? "1 task" : "\(count) tasks")
    }

    private func taskRow(_ task: ReviewTaskTotal, isFirst: Bool, isLast: Bool) -> some View {
        let expanded = expandedTasks.contains(task.id)
        let needsCategory = insights.tasks.contains { $0.id != task.id && $0.title == task.title }
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if expanded { expandedTasks.remove(task.id) } else { expandedTasks.insert(task.id) }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.control) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2).foregroundStyle(.secondary).frame(width: 10)
                        .accessibilityHidden(true)
                    // 色点的分类名写在同区的分类分配里；标题重复的事项另在标题后写出分类名。
                    HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.tight) {
                        CategoryDot(token: token(task.categoryID))
                            .help(FocusPresentation.categoryName(task.categoryID, in: snapshot))
                        Text(task.title).font(.callout.weight(.medium)).lineLimit(2)
                            .help(task.title)
                    }
                    if needsCategory {
                        Text(FocusPresentation.categoryName(task.categoryID, in: snapshot))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text(FocusPresentation.shortDuration(task.duration))
                        .font(.callout).monospacedDigit().fixedSize()
                }
                .padding(.top, isFirst ? 0 : FocusDesign.Space.control)
                .padding(.bottom, isLast && !expanded ? 0 : FocusDesign.Space.control)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? L10n.text("已展开", "Expanded") : L10n.text("已折叠", "Collapsed"))
            .accessibilityIdentifier("review.task.\(task.id.uuidString)")
            if expanded {
                members(task).padding(.bottom, isLast ? 0 : FocusDesign.Space.control)
            }
        }
    }

    // MARK: - 原记录的逐日贡献

    private struct RecordDay: Hashable {
        let sessionID: UUID
        let day: Date
    }

    private func members(_ task: ReviewTaskTotal) -> some View {
        let ids = Set(task.sessionIDs)
        let days = Dictionary(grouping: insights.spans.filter { ids.contains($0.sessionID) }) {
            RecordDay(sessionID: $0.sessionID, day: $0.id.day)
        }
        // spans 已按起点排序；同日不同记录用首段时刻区分。
        let entries = days.compactMap { key, spans -> (key: RecordDay, start: Date, duration: TimeInterval)? in
            guard let first = spans.first else { return nil }
            return (key, first.start, spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) })
        }.sorted { $0.start > $1.start }
        return VStack(spacing: FocusDesign.Space.control) {
            ForEach(entries, id: \.key) { entry in
                Button { select(entry.key.sessionID, entry.key.day) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(FocusPresentation.dayLabel(entry.start, timeZone: zone, format: "M/d HH:mm"))
                        Spacer(minLength: 4)
                        Text(FocusPresentation.shortDuration(entry.duration)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.vertical, 2).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(L10n.text("查看这条记录当天的片段与备注", "View intervals and notes for this session"))
                .accessibilityIdentifier("review.taskRecord.\(entry.key.sessionID.uuidString).\(DayBoundary(snapshot).day(containing: entry.key.day).storageValue)")
            }
        }
        .padding(.leading, FocusDesign.Space.group)
    }

    /// 分类条、色点与事项色点共用同一令牌；同一分类在本区只有一种颜色。
    private func token(_ categoryID: UUID?) -> String? {
        CategoryColor.token(for: categoryID, in: snapshot)
    }

    private var empty: some View {
        Text(L10n.text("暂无记录", "No records")).font(.callout).foregroundStyle(.secondary)
    }

    private func proportion(_ duration: TimeInterval) -> String {
        guard summary.total > 0 else { return "0%" }
        return (duration / summary.total).formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.current.locale))
    }
}
