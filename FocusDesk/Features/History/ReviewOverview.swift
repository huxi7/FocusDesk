/**
 * [INPUT]: 依赖 L10n、AppLanguage、本期派生缓存 ReviewPeriodFacts、FocusYardstick 的可比目标、本期行布局、本期卡、柱状图、节奏和投入分配。
 * [OUTPUT]: 提供概览页 ReviewOverview、可脱离控制器装入的页面内容 ReviewOverviewContent 与空时段文案 ReviewEmptyWording。
 * [POS]: 概览只回答一个问题：所选时段过得怎么样。整页随时段与分类筛选变化，没有不受筛选影响的区块。
 *        有记录时顺序固定：日期标题、本期与每日投入、专注节奏、投入分配。
 *        空时段只有一个事实，就是没有记录：日期标题之下只留一块居中的空状态，不摆全零的卡片与空柱位。
 *        所选分类没有记录而其他分类有记录时，空状态写出分类名，并提供回到全部分类的动作。
 *        本期凭据复用整次统计；宽度直接进入 Layout，不回写页面状态。
 *        ReviewOverviewContent 只接收值与回调，界面预览用示例数据装入同一份内容。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewOverview: View {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    @ViewState private var periodCache = ReviewPeriodFactsCache()

    var body: some View {
        TimelineView(.periodic(from: .now, by: ReviewPeriodFacts.refreshInterval)) { _ in
            let snapshot = controller.snapshot
            let now = controller.now
            let facts = periodCache.facts(snapshot: snapshot, period: navigation.period, filter: navigation.filter, now: now)
            ReviewOverviewContent(snapshot: snapshot, facts: facts, now: now, filter: navigation.filter,
                                  goal: FocusYardstick(snapshot).target(matching: navigation.filter),
                                  select: { date, sessionID in navigation.showDay(date, sessionID: sessionID) },
                                  showAllCategories: { navigation.filter = .all })
        }
    }
}

// MARK: - 页面排布

struct ReviewOverviewContent: View {
    let snapshot: WorkspaceSnapshot
    let facts: ReviewPeriodFacts
    let now: Date
    let filter: ReviewFilter
    /// 筛选范围与每日目标范围相同时的目标时长；否则为 nil，柱状图不画目标线。
    let goal: TimeInterval?
    /// 参数是统计日与要选中的记录；只进入当天时记录为 nil。
    let select: (Date, UUID?) -> Void
    let showAllCategories: () -> Void

    private var summary: ReviewSummary { facts.summary }
    private var insights: ReviewInsights { facts.insights }
    private var boundary: DayBoundary { DayBoundary(snapshot) }
    /// 日期范围是整页的标题，比区块标题高一级。
    private static let rangeFont = Font.title2.weight(.semibold)

    var body: some View {
        if insights.segmentCount == 0 {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                rangeTitle
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: ReviewPeriodMetrics.maximumWidth)
            .padding(FocusDesign.Space.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                    rangeTitle
                    periodRow
                    ReviewRhythm(summary: summary, insights: insights, snapshot: snapshot, boundary: boundary, select: select)
                    ReviewDistribution(summary: summary, insights: insights, snapshot: snapshot,
                                       select: { sessionID, date in select(date, sessionID) })
                }
                .frame(maxWidth: ReviewPeriodMetrics.maximumWidth)
                .padding(FocusDesign.Space.page)
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var rangeTitle: some View {
        if let first = summary.days.first, let last = summary.days.last {
            Text(dateRange(from: first.date, through: last.date))
                .font(Self.rangeFont)
                .accessibilityIdentifier("review.period.range")
        }
    }

    private var periodRow: some View {
        ReviewPeriodRowLayout {
            ReviewPeriodCard(summary: summary, previousTotal: insights.previousTotal, goal: goal, boundary: boundary)
            GroupBox {
                DailyReviewChart(days: summary.days, goal: goal, boundary: boundary, now: now) { select($0, nil) }
                    .frame(height: ReviewPeriodMetrics.chartHeight)
            } label: { Text(L10n.text("每日投入", "Daily focus")).font(FocusDesign.sectionTitle) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        let wording = ReviewEmptyWording.value(filterName: filterName,
                                               hasRecordsOutsideFilter: facts.hasRecordsOutsideFilter,
                                               previousTotal: insights.previousTotal)
        return ContentUnavailableView {
            Label(wording.title, systemImage: "clock")
        } description: {
            if let detail = wording.detail { Text(detail) }
        } actions: {
            if wording.offersAllCategories {
                Button(L10n.text("查看全部分类", "Show all categories"), action: showAllCategories)
                    .accessibilityIdentifier("review.empty.showAll")
            }
        }
        .accessibilityIdentifier("review.empty")
    }

    /// 筛选到单一范围时的名称；全部分类为 nil。
    private var filterName: String? {
        switch filter {
        case .all: nil
        case .uncategorized: FocusPresentation.categoryName(nil, in: snapshot)
        case .category(let id): FocusPresentation.categoryName(id, in: snapshot)
        }
    }

    private func dateRange(from first: Date, through last: Date) -> String {
        let calendar = boundary.calendar
        let sameYear = calendar.component(.year, from: first) == calendar.component(.year, from: last)
        let yearAtEnd = AppLanguage.current == .english
        let start = FocusPresentation.dayLabel(first, timeZone: boundary.timeZone,
                                               format: sameYear && yearAtEnd ? "M月d日" : "yyyy年M月d日")
        let end = FocusPresentation.dayLabel(last, timeZone: boundary.timeZone,
                                             format: sameYear && !yearAtEnd ? "M月d日" : "yyyy年M月d日")
        return "\(start) — \(end)"
    }
}

// MARK: - 空时段文案

/// 空时段只陈述事实：谁没有记录，以及读者接下来能看什么。
enum ReviewEmptyWording {
    struct Value: Equatable {
        var title: String
        var detail: String?
        /// 其他分类有记录时，提供回到全部分类的动作。
        var offersAllCategories: Bool
    }

    /// filterName 为 nil 表示全部分类。previousTotal 沿用同一筛选的上一同期总量。
    static func value(filterName: String?, hasRecordsOutsideFilter: Bool, previousTotal: TimeInterval) -> Value {
        if let filterName, hasRecordsOutsideFilter {
            return Value(title: L10n.text("「\(filterName)」在这一时段没有记录", "No records for “\(filterName)” in this period"),
                         detail: L10n.text("其他分类在这一时段有记录。", "Other categories have records for this period."),
                         offersAllCategories: true)
        }
        let title = L10n.text("这一时段没有记录", "No records for this period")
        guard previousTotal > 0 else { return Value(title: title, detail: nil, offersAllCategories: false) }
        let scope = filterName.map { L10n.text("「\($0)」", " in “\($0)”") } ?? ""
        let duration = FocusPresentation.shortDuration(previousTotal)
        return Value(title: title,
                     detail: L10n.text("上一同期\(scope)专注 \(duration)。", "You focused for \(duration)\(scope) in the previous period."),
                     offersAllCategories: false)
    }
}
