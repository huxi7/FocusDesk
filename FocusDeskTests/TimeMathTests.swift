/**
 * [INPUT]: 依赖片段交集、显式时区、午夜日界（H = 0）与固定日期。
 * [OUTPUT]: 验证跨午夜、夏令时、秒精度、空记录日边界、分类汇总与共享今日投入失效。
 * [POS]: 纯时间验收；锁定 H = 0 与旧午夜行为一致。非零日界由 DayBoundaryTests 覆盖。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("每日统计")
struct TimeMathTests {
    @Test("共享今日投入跟随运行、暂停、目标分类、日界、回拨和工作区替换")
    @MainActor
    func currentTotals() throws {
        let rig = try TestRig(now: testDate("2026-12-01T03:59:30Z"), dayStartHour: 4)
        let controller = rig.controller
        let empty = controller.snapshot
        let plan = FocusPlanController(workspace: controller.workspace, now: { controller.now })
        try controller.saveCategory(id: nil, name: "阅读")
        let id = try #require(controller.snapshot.categories.first?.id)
        try controller.start(title: "学习", categoryID: nil)
        rig.clock.advance(15)
        #expect(controller.todayTotals(at: controller.now).goal == 15)
        try controller.checkpoint()
        rig.clock.advance(30)
        #expect(controller.todayTotals(at: controller.now).today == 15)
        try controller.pause()
        rig.clock.advance(60)
        #expect(controller.todayTotals(at: controller.now).goal == 15)
        try plan.saveGoal(DailyGoal(categoryIDs: [id]))
        #expect(controller.todayTotals(at: controller.now).goal == 0)
        try controller.saveDayStartHour(0)
        #expect(controller.todayTotals(at: controller.now).today == 45)
        #expect(controller.todayTotals(at: empty.exportedAt).today == 45)
        try controller.replace(with: empty)
        #expect(controller.todayTotals(at: controller.now).today == 0)
    }

    @Test("23:40 至 00:20 为两天各贡献 20 分钟")
    func midnightUsesHalfOpenIntersections() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let start = testDate("2026-10-28T15:40:00Z")
        let end = testDate("2026-10-28T16:20:00Z")
        let session = endedSession(start: start, end: end)
        #expect(TimeMath.duration(of: session, at: end) == 40 * 60)
        #expect(TimeMath.contribution(of: session, on: start, boundary: DayBoundary(timeZone: zone, startHour: 0), now: end) == 20 * 60)
        #expect(TimeMath.contribution(of: session, on: end, boundary: DayBoundary(timeZone: zone, startHour: 0), now: end) == 20 * 60)
        #expect(session.segments.count == 1)
    }

    @Test("暂停跨午夜只分配专注片段")
    func pauseAcrossMidnightContributesNothing() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let start = testDate("2026-10-28T15:30:00Z")
        let pause = testDate("2026-10-28T15:40:00Z")
        let resume = testDate("2026-10-28T16:20:00Z")
        let end = testDate("2026-10-28T16:40:00Z")
        var session = endedSession(start: start, end: pause)
        session.endedAt = end
        session.segments.append(SegmentRecord(sessionID: session.id, startedAt: resume, endedAt: end))
        #expect(TimeMath.contribution(of: session, on: start, boundary: DayBoundary(timeZone: zone, startHour: 0), now: end) == 10 * 60)
        #expect(TimeMath.contribution(of: session, on: end, boundary: DayBoundary(timeZone: zone, startHour: 0), now: end) == 20 * 60)
        #expect(TimeMath.duration(of: session, at: end) == 30 * 60)
    }

    @Test("春季夏令时日只有 23 小时")
    func springDSTDayDoesNotAssume86400Seconds() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let start = testDate("2026-03-08T08:00:00Z")
        let end = testDate("2026-03-09T07:00:00Z")
        let session = endedSession(start: start, end: end)
        #expect(TimeMath.contribution(of: session, on: start, boundary: DayBoundary(timeZone: zone, startHour: 0), now: end) == 23 * 3_600)
        #expect(TimeMath.contribution(of: session, on: end, boundary: DayBoundary(timeZone: zone, startHour: 0), now: end) == 0)
    }

    @Test("秋季夏令时日包含重复的一小时")
    func autumnDSTDayHas25Hours() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let start = testDate("2026-11-01T07:00:00Z")
        let end = testDate("2026-11-02T08:00:00Z")
        let session = endedSession(start: start, end: end)
        #expect(TimeMath.contribution(of: session, on: start, boundary: DayBoundary(timeZone: zone, startHour: 0), now: end) == 25 * 3_600)
        #expect(TimeMath.contribution(of: session, on: end, boundary: DayBoundary(timeZone: zone, startHour: 0), now: end) == 0)
    }

    @Test("先汇总原始秒数，未分类计入总量")
    func aggregationPreservesSecondsBeforeFormatting() {
        let start = testDate("2026-10-28T10:00:00Z")
        let first = endedSession(start: start, end: start.addingTimeInterval(20.25))
        let second = endedSession(start: start.addingTimeInterval(60), end: start.addingTimeInterval(100.75))
        let now = start.addingTimeInterval(120)
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", sessions: [first, second])
        let summary = TimeMath.summary(snapshot: snapshot, on: start, now: now)
        #expect(summary.total == 61)
        #expect(summary.categories.count == 1)
        #expect(summary.categories.first?.categoryID == nil)
        #expect(summary.categories.first?.duration == 61)
        #expect(TimeMath.clockDuration(summary.total) == "01:01")
    }

    @Test("历史按实际工作时间排序，不按补录时间排序")
    func manualEntrySortUsesItsSegments() {
        let morning = testDate("2026-10-28T08:00:00Z")
        let afternoon = testDate("2026-10-28T13:00:00Z")
        let now = testDate("2026-10-28T20:00:00Z")
        let manual = endedSession(title: "上午补记", start: morning, end: morning.addingTimeInterval(60), source: .manual, createdAt: now)
        let timer = endedSession(title: "下午工作", start: afternoon, end: afternoon.addingTimeInterval(60))
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", sessions: [manual, timer])
        let summary = TimeMath.summary(snapshot: snapshot, on: morning, now: now)
        #expect(summary.sessions.map(\.id) == [timer.id, manual.id])
    }

    @Test("快照的统计时区决定日期归属")
    func summaryUsesPersistedTimeZone() {
        let start = testDate("2026-10-28T16:00:00Z")
        let end = start.addingTimeInterval(60)
        let session = endedSession(start: start, end: end)
        let snapshot = WorkspaceSnapshot(exportedAt: end, timeZoneIdentifier: "Asia/Shanghai", dayStartHour: 0, sessions: [session])
        #expect(TimeMath.summary(snapshot: snapshot, on: testDate("2026-10-28T04:00:00Z"), now: end).total == 0)
        #expect(TimeMath.summary(snapshot: snapshot, on: testDate("2026-10-29T04:00:00Z"), now: end).total == 60)
    }

    @Test("单次日交集保留空记录、最早片段排序与半开边界")
    func summaryPreservesEmptySessionsAndSegmentOrdering() {
        let start = testDate("2026-11-01T07:00:00Z")
        let end = testDate("2026-11-02T08:00:00Z")
        let empty = SessionRecord(title: "待记录", status: .ended, createdAt: start, updatedAt: start)
        let nextDay = SessionRecord(title: "次日记录", status: .ended, createdAt: end, updatedAt: end)
        var segments = endedSession(start: start.addingTimeInterval(7_200), end: start.addingTimeInterval(7_260))
        segments.segments.append(SegmentRecord(sessionID: segments.id, startedAt: start.addingTimeInterval(60),
                                               endedAt: start.addingTimeInterval(90.5)))
        let later = endedSession(start: start.addingTimeInterval(3_600), end: start.addingTimeInterval(3_660))
        let snapshot = WorkspaceSnapshot(exportedAt: end, timeZoneIdentifier: "America/Los_Angeles", dayStartHour: 0,
                                         sessions: [nextDay, segments, empty, later])
        let summary = TimeMath.summary(snapshot: snapshot, on: start, now: end)
        #expect(summary.sessions.map(\.id) == [later.id, segments.id, empty.id])
        #expect(summary.total == 150.5)
        #expect(summary.categories.first?.duration == 150.5)
        #expect(TimeMath.summary(snapshot: snapshot, on: end, now: end).sessions.map(\.id) == [nextDay.id])
    }
}
