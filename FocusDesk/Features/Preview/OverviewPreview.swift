/**
 * [INPUT]: 依赖 L10n 的双语文案、PreviewWorkspace 的示例快照与固定时钟、ReviewPeriodFactsCache 的本期派生、
 *          ReviewCategoryPicker 的筛选菜单、FocusYardstick 的可比目标与 ReviewOverviewContent 的概览内容。
 * [OUTPUT]: 提供分类、每日目标范围和空时段的概览预览。
 * [POS]: Preview 的概览验收区。装入与工作台相同的概览内容，三种状态随时可切：
 *        有记录、所选分类无记录、整段无记录。后两种是空状态，真实数据下不一定能遇到。
 *        状态只改派生输入：换筛选或去掉示例记录的副本，不写示例工作区。
 *        空状态里的“查看全部分类”切回有记录；点击柱位与片段不做任何事。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum OverviewSample: CaseIterable, Identifiable {
    case recorded, filteredEmpty, empty
    var id: Self { self }

    var title: String {
        switch self {
        case .recorded: L10n.text("有记录", "With records")
        case .filteredEmpty: L10n.text("所选分类无记录", "Empty category")
        case .empty: L10n.text("整段无记录", "Empty period")
        }
    }

    /// 该状态下概览读取的快照与筛选。
    func input(from snapshot: WorkspaceSnapshot, filter: ReviewFilter) -> (snapshot: WorkspaceSnapshot, filter: ReviewFilter) {
        switch self {
        case .recorded:
            return (snapshot, filter.validated(in: snapshot))
        case .filteredEmpty:
            // 取一个没有任何记录的分类；示例里没有时退到未分类。
            let used = Set(snapshot.sessions.compactMap(\.categoryID))
            let idle = snapshot.categories.first { !used.contains($0.id) }
            return (snapshot, idle.map { .category($0.id) } ?? .uncategorized)
        case .empty:
            var value = snapshot
            value.sessions = []
            return (value, .all)
        }
    }
}

struct OverviewPreview: View {
    let workspace: PreviewWorkspace
    @ViewState private var sample = OverviewSample.recorded
    @ViewState private var filter = ReviewFilter.all
    @ViewState private var cache = ReviewPeriodFactsCache()

    /// 容得下日期标题与首行两张卡；其余内容在框内滚动。
    private static let height: CGFloat = 400

    var body: some View {
        let input = sample.input(from: workspace.controller.snapshot, filter: filter)
        let now = workspace.controller.now
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            Text(L10n.text("概览随时段与分类筛选变化。没有片段的时段只显示一块居中的空状态。", "The overview reflects the selected dates and category. If there are no sessions, a message replaces the charts."))
                .font(FocusDesign.detail).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FocusDesign.Space.row) { controls }
                VStack(alignment: .leading, spacing: FocusDesign.Space.row) { controls }
            }
            .onChange(of: input.snapshot.dailyGoal) { _, _ in filter = filter.validated(in: input.snapshot) }
            .onChange(of: input.snapshot.categories) { _, _ in filter = filter.validated(in: input.snapshot) }
            ReviewOverviewContent(snapshot: input.snapshot,
                                  facts: cache.facts(snapshot: input.snapshot, period: .recent, filter: input.filter, now: now),
                                  now: now, filter: input.filter,
                                  goal: FocusYardstick(input.snapshot).target(matching: input.filter),
                                  select: { _, _ in }, showAllCategories: { sample = .recorded; filter = .all })
                .frame(height: Self.height)
                .overlay { RoundedRectangle(cornerRadius: FocusDesign.cornerRadius).strokeBorder(.separator) }
        }
        .accessibilityIdentifier("preview.overview")
    }

    @ViewBuilder private var controls: some View {
        Picker(L10n.text("概览状态", "Overview sample"), selection: $sample) {
            ForEach(OverviewSample.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityIdentifier("preview.overviewSample")
        if sample == .recorded {
            ReviewCategoryPicker(snapshot: workspace.controller.snapshot, selection: $filter)
        }
    }
}
