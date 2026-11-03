/**
 * [INPUT]: 依赖 FocusDesign、分类汇总、事项排行、快照分类名与记录定位回调。
 * [OUTPUT]: 提供宽窗并列、窄窗纵排的分类占比和事项排行。
 * [POS]: 展示投入分配；同名事项按记录标识保留独立事实。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewDistribution: View {
    let summary: ReviewSummary
    let insights: ReviewInsights
    let snapshot: WorkspaceSnapshot
    let wide: Bool
    let select: (ReviewTaskTotal) -> Void

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: FocusDesign.Space.section)) : AnyLayout(VStackLayout(spacing: FocusDesign.Space.section))
        layout {
            GroupBox {
                VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                    if summary.categories.isEmpty { empty }
                    ForEach(summary.categories) { category in
                        VStack(spacing: FocusDesign.Space.control) {
                            HStack {
                                Text(category.name).lineLimit(1).help(category.name)
                                Spacer(minLength: 8)
                                Text(FocusPresentation.shortDuration(category.duration)).monospacedDigit()
                                Text(proportion(category.duration)).foregroundStyle(.secondary).monospacedDigit()
                            }.font(.callout)
                            ProgressView(value: summary.total > 0 ? category.duration / summary.total : 0)
                                .controlSize(.small).accessibilityHidden(true)
                        }.accessibilityElement(children: .combine)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text("分类分配").font(.headline) }
            GroupBox {
                VStack(alignment: .leading, spacing: 0) {
                    if insights.tasks.isEmpty { empty }
                    ForEach(Array(insights.tasks.prefix(5).enumerated()), id: \.element.id) { index, task in
                        if index > 0 { Divider().padding(.vertical, 10) }
                        Button { select(task) } label: {
                            HStack(spacing: FocusDesign.Space.row) {
                                Text("\(index + 1)").font(.caption).foregroundStyle(.tertiary).frame(width: 12)
                                VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                                    Text(task.title).font(.callout).lineLimit(1)
                                    Text(FocusPresentation.categoryName(task.categoryID, in: snapshot) + " · " +
                                         FocusPresentation.dayLabel(task.latestDate, timeZone: FocusPresentation.timeZone(for: snapshot), format: "M/d"))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Text(FocusPresentation.shortDuration(task.duration)).font(.callout).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help("\(task.title) · 查看记录")
                            .accessibilityIdentifier("review.task.\(task.id.uuidString)")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text("投入最多的事项 · 前 5 项").font(.headline) }
        }
    }

    private var empty: some View {
        Text("当前时段与分类下暂无记录").font(.callout).foregroundStyle(.secondary).padding(.vertical, 16)
    }

    private func proportion(_ duration: TimeInterval) -> String {
        guard summary.total > 0 else { return "0%" }
        return (duration / summary.total).formatted(.percent.precision(.fractionLength(0)))
    }
}
