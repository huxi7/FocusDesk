/**
 * [INPUT]: 依赖 ReviewSummary 与 ReviewInsights 的片段派生、记录、分类、时段、筛选、目标范围与统计时区。
 * [OUTPUT]: 提供 ReviewPeriodFacts 与页面局部的 ReviewPeriodFactsCache。
 *           空时段额外给出“筛选之外是否有记录”，概览据此决定空状态的文案与动作。
 * [POS]: 本期统计的内存复用边界。输入相同时复用整次派生，不维护增量累计或写入存储。
 *        时间凭据按概览的一分钟节奏推进，同期比较与开放片段随之更新。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct ReviewPeriodFacts {
    /// 概览的刷新节奏。进行中的片段按分钟增长，不逐秒派生。
    static let refreshInterval: TimeInterval = 60

    let summary: ReviewSummary
    let insights: ReviewInsights
    /// 所选分类在本期没有片段，而全部分类合计有投入。只在空时段且筛选了分类时才多派生一次。
    let hasRecordsOutsideFilter: Bool

    init(snapshot: WorkspaceSnapshot, period: ReviewPeriod, filter: ReviewFilter, now: Date) {
        summary = ReviewSummary(snapshot: snapshot, period: period, filter: filter, now: now)
        insights = ReviewInsights(snapshot: snapshot, summary: summary, filter: filter, now: now)
        hasRecordsOutsideFilter = filter != .all && insights.segmentCount == 0
            && ReviewSummary(snapshot: snapshot, period: period, filter: .all, now: now).total > 0
    }
}

@MainActor
final class ReviewPeriodFactsCache {
    typealias Deriving = (WorkspaceSnapshot, ReviewPeriod, ReviewFilter, Date) -> ReviewPeriodFacts

    private struct Stamp: Equatable {
        let sessions: [SessionRecord]
        let categories: [CategoryRecord]
        let period: ReviewPeriod
        let filter: ReviewFilter
        let goalCategoryIDs: Set<UUID>?
        let dayStartHour: Int
        let timeZone: String
        let minute: Int

        init(snapshot: WorkspaceSnapshot, period: ReviewPeriod, filter: ReviewFilter, now: Date) {
            sessions = snapshot.sessions
            categories = snapshot.categories
            self.period = period
            self.filter = filter
            goalCategoryIDs = filter == .dailyGoal ? FocusYardstick(snapshot).activeCategoryIDs : nil
            dayStartHour = snapshot.dayStartHour
            timeZone = snapshot.timeZoneIdentifier
            minute = Int(floor(now.timeIntervalSinceReferenceDate / ReviewPeriodFacts.refreshInterval))
        }
    }

    private let derive: Deriving
    private var cached: (stamp: Stamp, facts: ReviewPeriodFacts)?

    init(derive: @escaping Deriving = { ReviewPeriodFacts(snapshot: $0, period: $1, filter: $2, now: $3) }) {
        self.derive = derive
    }

    func facts(snapshot: WorkspaceSnapshot, period: ReviewPeriod, filter: ReviewFilter, now: Date) -> ReviewPeriodFacts {
        let stamp = Stamp(snapshot: snapshot, period: period, filter: filter, now: now)
        if let cached, cached.stamp == stamp { return cached.facts }
        let facts = derive(snapshot, period, filter, now)
        cached = (stamp, facts)
        return facts
    }
}
