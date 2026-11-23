/**
 * [INPUT]: 依赖本期派生缓存、可控时间与隔离工作区快照。
 * [OUTPUT]: 验证布局和账本刷新不重算，记录、分类、筛选、日界与分钟推进后重新派生。
 * [POS]: 概览缓存的正确性边界。结果必须与直接按片段派生一致，不读真实工作区。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("本期统计复用")
@MainActor
struct ReviewPeriodFactsTests {
    @Test("相同输入和仅账本变化复用，分钟推进后结果与直接派生一致")
    func ignoresPresentationChangesAndRefreshesTime() {
        let now = testDate("2026-11-13T12:00:00Z")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: .gmt)
        snapshot.sessions = [endedSession(start: now.addingTimeInterval(-3_600), end: now)]
        var calls = 0
        let cache = ReviewPeriodFactsCache { snapshot, period, filter, now in
            calls += 1
            return ReviewPeriodFacts(snapshot: snapshot, period: period, filter: filter, now: now)
        }
        let first = cache.facts(snapshot: snapshot, period: .recent, filter: .all, now: now)
        for _ in 0..<100 { _ = cache.facts(snapshot: snapshot, period: .recent, filter: .all, now: now) }
        snapshot.exportedAt = now.addingTimeInterval(20)
        snapshot.ritualState.lastCelebratedDay = DayBoundary(snapshot).day(containing: now)
        _ = cache.facts(snapshot: snapshot, period: .recent, filter: .all, now: now.addingTimeInterval(30))
        #expect(calls == 1 && first.summary.total == 3_600)
        let later = now.addingTimeInterval(60)
        let actual = cache.facts(snapshot: snapshot, period: .recent, filter: .all, now: later)
        let expected = ReviewPeriodFacts(snapshot: snapshot, period: .recent, filter: .all, now: later)
        #expect(calls == 2)
        #expect(actual.summary.days.map(\.total) == expected.summary.days.map(\.total))
        #expect(actual.insights.previousTotal == expected.insights.previousTotal)
        #expect(actual.insights.tasks.map(\.duration) == expected.insights.tasks.map(\.duration))
    }

    @Test("记录、分类、时段、筛选、日界或时区变化都重新派生")
    func everyStatisticalInputInvalidates() {
        let now = testDate("2026-11-13T12:00:00Z")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: .gmt)
        var calls = 0
        let cache = ReviewPeriodFactsCache { snapshot, period, filter, now in
            calls += 1
            return ReviewPeriodFacts(snapshot: snapshot, period: period, filter: filter, now: now)
        }
        func read(_ period: ReviewPeriod = .recent, _ filter: ReviewFilter = .all) -> ReviewPeriodFacts {
            cache.facts(snapshot: snapshot, period: period, filter: filter, now: now)
        }
        _ = read()
        snapshot.sessions = [endedSession(start: now.addingTimeInterval(-3_600), end: now)]
        #expect(read().summary.total == 3_600)
        _ = read(.lastWeek)
        _ = read(.lastWeek, .uncategorized)
        snapshot.categories = [CategoryRecord(name: "数学", createdAt: now, updatedAt: now)]
        _ = read(.lastWeek, .uncategorized)
        snapshot.dayStartHour = 0
        _ = read(.lastWeek, .uncategorized)
        snapshot.timeZoneIdentifier = "Asia/Shanghai"
        _ = read(.lastWeek, .uncategorized)
        #expect(calls == 7)
    }

    @Test("筛选之外是否有记录：只在所选分类为空而全部分类有投入时成立")
    func reportsRecordsOutsideFilter() {
        let now = testDate("2026-11-13T12:00:00Z")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: .gmt)
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now)
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now)
        snapshot.categories = [math, english]
        func facts(_ filter: ReviewFilter) -> ReviewPeriodFacts {
            ReviewPeriodFacts(snapshot: snapshot, period: .recent, filter: filter, now: now)
        }
        #expect(!facts(.all).hasRecordsOutsideFilter && !facts(.category(math.id)).hasRecordsOutsideFilter, "整段无记录")
        snapshot.sessions = [endedSession(start: now.addingTimeInterval(-3_600), end: now, categoryID: math.id)]
        #expect(facts(.category(english.id)).hasRecordsOutsideFilter)
        #expect(facts(.uncategorized).hasRecordsOutsideFilter)
        #expect(!facts(.category(math.id)).hasRecordsOutsideFilter, "所选分类有记录")
        #expect(!facts(.all).hasRecordsOutsideFilter, "全部分类没有“之外”")
    }
}
