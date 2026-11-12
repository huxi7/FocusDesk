/**
 * [INPUT]: 依赖 CategoryTotals 的统计日派生与 SessionEditing 的分类删除规则。
 * [OUTPUT]: 验证分类累计投入按统计日裁切、窗口过滤，以及有记录或被每日目标统计的分类禁止删除。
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
