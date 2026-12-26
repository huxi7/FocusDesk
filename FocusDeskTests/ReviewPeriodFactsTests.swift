/**
 * [INPUT]: 依赖本期统计缓存、可控时间、隔离工作区、概览预览与记录页导航。
 * [OUTPUT]: 验证目标筛选在概览、记录与摘要中的一致性，覆盖统计输入变化与缓存复用。
 * [POS]: 概览缓存的正确性边界。结果必须与直接按片段派生一致，不读真实工作区。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("本期统计复用")
@MainActor
struct ReviewPeriodFactsTests {
    @Test("计入每日目标在本期、同期、时间轴与每日摘要取相同范围，保留归档分类")
    func dailyGoalScopeIsConsistent() throws {
        let now = testDate("2026-11-02T12:00:00Z")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: .gmt)
        snapshot.dayStartHour = 4
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now)
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, isArchived: true)
        let coding = CategoryRecord(name: "开发", createdAt: now, updatedAt: now)
        snapshot.categories = [math, english, coding]
        let goal = DailyGoal(targetSeconds: 5_400, categoryIDs: [math.id, english.id])
        snapshot.dailyGoal = goal
        func record(_ title: String, _ id: UUID?, _ start: String, _ end: String) -> SessionRecord {
            endedSession(title: title, start: testDate(start), end: testDate(end), categoryID: id)
        }
        snapshot.sessions = [
            record("上期练习", math.id, "2026-10-26T03:45:00Z", "2026-10-26T04:15:00Z"),
            record("上期开发", coding.id, "2026-10-26T10:00:00Z", "2026-10-26T10:30:00Z"),
            record("上期听力", english.id, "2026-10-26T11:00:00Z", "2026-10-26T14:00:00Z"),
            record("练习", math.id, "2026-11-02T03:30:00Z", "2026-11-02T05:00:00Z"),
            record("听力", english.id, "2026-11-02T06:00:00Z", "2026-11-02T06:30:00Z"),
            record("调试", coding.id, "2026-11-02T07:00:00Z", "2026-11-02T08:00:00Z"),
            record("杂事", nil, "2026-11-02T09:00:00Z", "2026-11-02T10:00:00Z")
        ]
        let navigation = WorkbenchNavigation()
        navigation.filter = .dailyGoal
        let facts = ReviewPeriodFacts(snapshot: snapshot, period: .thisWeek, filter: navigation.filter, now: now)
        #expect(facts.summary.total == goal.duration(snapshot: snapshot, on: now, now: now))
        #expect(facts.summary.total == 5_400)
        #expect(facts.summary.categories.map(\.name) == ["数学", "英语"])
        #expect(facts.insights.previousTotal == 4_500)
        #expect(facts.insights.tasks.map(\.title) == ["练习", "听力"])
        #expect(facts.insights.spans.map(\.title) == ["练习", "听力"])
        let target = FocusYardstick(snapshot).target(matching: navigation.filter)
        #expect(target == goal.targetSeconds)
        #expect(ReviewPeriodWording.days(facts.summary.days, goal: target).value == "1 / 1 天")
        let day = try #require(facts.summary.days.first?.date)
        navigation.showDay(day)
        #expect(navigation.filter == .dailyGoal)
        let spans = ReviewInsights.spans(snapshot: snapshot, on: day, filter: navigation.filter, now: now)
        #expect(spans.map(\.title) == ["练习", "听力"])
        let text = ReviewSummary.dayText(snapshot: snapshot, date: day, now: now, filter: navigation.filter)
        #expect(text.contains("合计：1时30分") && text.contains("数学：1时0分") && text.contains("英语：30分"))
        #expect(!text.contains("调试") && !text.contains("杂事") && !text.contains("上期"))
    }

    @Test("同一分钟切换目标范围立即刷新，调整门槛复用统计，停用或不限定分类回到全部")
    func dailyGoalCacheTracksMembership() {
        let now = testDate("2026-11-02T12:00:00Z")
        var snapshot = validSnapshot(now: now)
        let math = snapshot.categories[0]
        let coding = CategoryRecord(name: "开发", createdAt: now, updatedAt: now)
        snapshot.categories.append(coding)
        var calls = 0
        let cache = ReviewPeriodFactsCache { snapshot, period, filter, now in
            calls += 1
            return ReviewPeriodFacts(snapshot: snapshot, period: period, filter: filter, now: now)
        }
        func read() -> ReviewPeriodFacts {
            cache.facts(snapshot: snapshot, period: .recent, filter: .dailyGoal, now: now)
        }
        #expect(ReviewFilter.dailyGoal.validated(in: snapshot) == .all)
        snapshot.dailyGoal = DailyGoal(categoryIDs: [math.id, coding.id])
        #expect(ReviewFilter.dailyGoal.validated(in: snapshot) == .dailyGoal)
        #expect(read().summary.total == 1_800)
        snapshot.dailyGoal = DailyGoal(targetSeconds: 3_600, categoryIDs: [coding.id, math.id])
        #expect(read().summary.total == 1_800 && calls == 1)
        snapshot.dailyGoal?.categoryIDs = [coding.id]
        #expect(read().hasRecordsOutsideFilter && calls == 2)
        snapshot.dailyGoal?.isEnabled = false
        #expect(ReviewFilter.dailyGoal.validated(in: snapshot) == .all)
        #expect(FocusYardstick(snapshot).target(matching: .dailyGoal) == nil)
        #expect(read().summary.total == 1_800 && calls == 3)
        snapshot.dailyGoal = DailyGoal()
        #expect(ReviewFilter.dailyGoal.validated(in: snapshot) == .all)
    }

    @Test("概览预览可切换目标筛选和两种空状态，菜单语言即时变化，工作区保持原样")
    func previewSupportsGoalAndEmptyStates() throws {
        let workspace = try PreviewWorkspace()
        let snapshot = workspace.controller.snapshot
        let goal = OverviewSample.recorded.input(from: snapshot, filter: .dailyGoal)
        #expect(goal.filter == .dailyGoal)
        #expect(FocusYardstick(goal.snapshot).target(matching: goal.filter) == snapshot.dailyGoal?.targetSeconds)
        #expect(OverviewSample.filteredEmpty.input(from: snapshot, filter: .dailyGoal).filter != .dailyGoal)
        #expect(OverviewSample.empty.input(from: snapshot, filter: .dailyGoal).snapshot.sessions.isEmpty)
        #expect(workspace.controller.snapshot == snapshot)
        L10n.$context.withValue(LanguageContext()) {
            #expect(goal.filter.title(in: snapshot) == "计入每日目标")
            L10n.context.apply(.english)
            #expect(goal.filter.title(in: snapshot) == "Goal categories")
            #expect(goal.filter.emptyDayTitle.contains("goal"))
        }
    }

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
