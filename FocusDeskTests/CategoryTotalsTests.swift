/**
 * [INPUT]: 依赖 CategoryTotals、CategoryUsage、TimeMath 的单日汇总与 SessionEditing 的分类删除规则。
 * [OUTPUT]: 验证双窗口累计与逐日汇总一致。覆盖夏令时、回拨、空记录、未分类和分类删除。
 * [POS]: 分类页的数据行为；纯派生与内存存储，不创建数据库。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("分类页数据")
@MainActor
struct CategoryTotalsTests {
    @Test("累计投入按分类聚合，未分类不计入")
    func totalsGroupByCategory() throws {
        let now = testDate("2026-11-05T12:00:00Z")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.dayStartHour = 0
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "blue")
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, colorToken: "purple")
        snapshot.categories = [math, english]
        snapshot.sessions = [
            endedSession(title: "导数", start: testDate("2026-11-04T09:00:00Z"), end: testDate("2026-11-04T10:00:00Z"), categoryID: math.id),
            endedSession(title: "阅读", start: testDate("2026-11-05T09:00:00Z"), end: testDate("2026-11-05T10:30:00Z"), categoryID: english.id),
            endedSession(title: "杂事", start: testDate("2026-11-05T11:00:00Z"), end: testDate("2026-11-05T11:30:00Z"))
        ]
        let totals = CategoryTotals.totals(snapshot: snapshot, from: nil, now: now)
        #expect(totals[math.id] == 3600)
        #expect(totals[english.id] == 5400)
        #expect(totals.count == 2)
    }

    @Test("给定窗口只统计窗口内的统计日")
    func totalsRespectWindow() throws {
        let now = testDate("2026-11-05T12:00:00Z")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.dayStartHour = 0
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "blue")
        snapshot.categories = [math]
        snapshot.sessions = [
            endedSession(title: "昨天", start: testDate("2026-11-04T09:00:00Z"), end: testDate("2026-11-04T10:00:00Z"), categoryID: math.id),
            endedSession(title: "今天", start: testDate("2026-11-05T09:00:00Z"), end: testDate("2026-11-05T10:00:00Z"), categoryID: math.id)
        ]
        let recent = CategoryTotals.totals(snapshot: snapshot, from: testDate("2026-11-05T00:00:00Z"), now: now)
        #expect(recent[math.id] == 3600)
        let all = CategoryTotals.totals(snapshot: snapshot, from: nil, now: now)
        #expect(all[math.id] == 7200)
    }

    @Test("跨夏令时与 04:00 日界的两种累计与逐日汇总一致", arguments: [
        ("2026-02-14T12:00:00Z", "2026-03-15T19:00:00Z"),
        ("2026-10-17T11:00:00Z", "2026-11-15T20:00:00Z")
    ])
    func bothWindowsMatchDailySummaries(_ sample: (String, String)) {
        let first = testDate(sample.0)
        let now = testDate(sample.1)
        let category = CategoryRecord(name: "数学", createdAt: first, updatedAt: first)
        let start = first.addingTimeInterval(-1800)
        var session = endedSession(start: start, end: first.addingTimeInterval(300), categoryID: category.id)
        session.status = .running
        session.endedAt = nil
        session.segments.append(SegmentRecord(sessionID: session.id, startedAt: first.addingTimeInterval(600)))
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "America/Los_Angeles", dayStartHour: 4,
                                         categories: [category], sessions: [session])
        let result = CategoryUsage(snapshot: snapshot, now: now)
        let boundary = DayBoundary(snapshot)
        let today = boundary.day(containing: now)
        let recent = (0..<30).reduce(0.0) { subtotal, offset in
            let date = boundary.start(of: today.adding(days: -offset))
            return subtotal + TimeMath.summary(snapshot: snapshot, on: date, now: now).total
        }
        #expect(recent == now.timeIntervalSince(first) - 300)
        #expect(result.recent == [category.id: recent])
        #expect(result.all == [category.id: recent + 1800])
        #expect(CategoryTotals.totals(snapshot: snapshot, from: first.addingTimeInterval(3600), now: now) == result.recent)
    }

    @Test("回拨后关闭片段保留至日末，开放片段不超过当前时刻")
    func rollbackPreservesOnlyConfirmedTimeWithinToday() {
        let now = testDate("2026-11-05T12:00:00Z")
        let limit = testDate("2026-11-06T04:00:00Z")
        let id = UUID()
        let confirmed = endedSession(start: limit.addingTimeInterval(-600), end: limit.addingTimeInterval(1200), categoryID: id)
        var snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", dayStartHour: 4, sessions: [confirmed])
        let result = CategoryUsage(snapshot: snapshot, now: now)
        #expect(result.all == [id: 600])
        #expect(result.recent == result.all)
        #expect(CategoryTotals.totals(snapshot: snapshot, from: limit, now: now).isEmpty)

        snapshot.sessions[0].status = .running
        snapshot.sessions[0].endedAt = nil
        snapshot.sessions[0].segments[0].endedAt = nil
        #expect(CategoryUsage(snapshot: snapshot, now: now) == CategoryUsage())
        snapshot.sessions[0].segments[0].startedAt = now.addingTimeInterval(-60.5)
        let running = CategoryUsage(snapshot: snapshot, now: now)
        #expect(running.all == [id: 60.5])
        #expect(running.recent == running.all)
    }

    @Test("窗口内空记录保留零值，全部窗口从最早片段所在日起算，未分类没有累计键")
    func emptySessionsRespectWindowBounds() {
        let now = testDate("2026-11-05T12:00:00Z")
        let id = UUID()
        let empty = SessionRecord(title: "阅读", categoryID: id, status: .ended,
                                  createdAt: now, endedAt: now, updatedAt: now)
        var snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", sessions: [empty])
        let onlyEmpty = CategoryUsage(snapshot: snapshot, now: now)
        #expect(onlyEmpty.all.isEmpty)
        #expect(onlyEmpty.recent == [id: 0])
        snapshot.sessions.append(endedSession(start: now.addingTimeInterval(-600), end: now))
        let withUncategorized = CategoryUsage(snapshot: snapshot, now: now)
        #expect(withUncategorized.all == [id: 0])
        #expect(withUncategorized.recent == withUncategorized.all)
    }

    @Test("新分类领取颜色，无记录时可以直接删除")
    func deleteCategoryWithoutSessions() throws {
        let rig = try TestRig(now: testDate("2026-11-05T12:00:00Z"))
        try rig.controller.saveCategory(id: nil, name: "数学")
        let category = try #require(rig.controller.snapshot.categories.first)
        #expect(category.colorToken == "blue")
        try rig.controller.saveCategory(id: nil, name: "英语")
        #expect(rig.controller.snapshot.categories.map(\.colorToken) == ["blue", "purple"])
        try rig.controller.deleteCategory(id: category.id)
        #expect(rig.controller.snapshot.categories.map(\.name) == ["英语"])
    }

    @Test("改色保留其他字段，未知颜色被拒绝")
    func recolorCategory() throws {
        let rig = try TestRig(now: testDate("2026-11-05T12:00:00Z"))
        try rig.controller.saveCategory(id: nil, name: "数学")
        let category = try #require(rig.controller.snapshot.categories.first)
        try rig.controller.saveCategory(id: category.id, name: "高等数学", colorToken: "teal")
        let updated = try #require(rig.controller.snapshot.categories.first)
        #expect(updated.name == "高等数学")
        #expect(updated.colorToken == "teal")
        #expect(updated.id == category.id)
        #expect(throws: (any Error).self) {
            try rig.controller.saveCategory(id: category.id, name: "高等数学", colorToken: "magenta")
        }
    }

    @Test("已被记录引用的分类禁止删除")
    func deleteCategoryWithSessionsIsRejected() throws {
        let rig = try TestRig(now: testDate("2026-11-05T12:00:00Z"))
        try rig.controller.saveCategory(id: nil, name: "数学")
        let category = try #require(rig.controller.snapshot.categories.first)
        try rig.controller.start(title: "导数", categoryID: category.id)
        rig.clock.advance(600)
        try rig.controller.end()
        #expect(throws: (any Error).self) { try rig.controller.deleteCategory(id: category.id) }
        #expect(rig.controller.snapshot.categories.count == 1)
    }

    @Test("每日目标统计的空分类拒绝删除并说明原因；调整范围后可以删除，浮窗草稿随之清除")
    func deleteCategoryInGoalScopeIsRejected() throws {
        let rig = try TestRig(now: testDate("2026-11-05T12:00:00Z"))
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        try rig.controller.saveCategory(id: nil, name: "数学")
        let category = try #require(rig.controller.snapshot.categories.first)
        try plan.saveGoal(DailyGoal(categoryIDs: [category.id]))
        rig.controller.draftCategoryID = category.id

        #expect(!rig.controller.perform { try rig.controller.deleteCategory(id: category.id) })
        #expect(rig.controller.errorMessage == "每日目标正在统计该分类。请先在计划页调整目标范围。")
        #expect(rig.controller.snapshot.categories.count == 1)
        #expect(rig.controller.draftCategoryID == category.id)

        try plan.saveGoal(DailyGoal())
        try rig.controller.deleteCategory(id: category.id)
        #expect(rig.controller.snapshot.categories.isEmpty)
        #expect(rig.controller.draftCategoryID == nil)
    }
}
