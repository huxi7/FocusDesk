/**
 * [INPUT]: 依赖记录草稿、分类引用和统一保存入口。
 * [OUTPUT]: 验证人工修正、备注基线冲突、非法输入与汇总重算。
 * [POS]: 历史编辑验收；错误草稿不得覆盖原有事实。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("补记与修正")
@MainActor
struct EditingTests {
    @Test("多段补记保留空白间隔，修改后所有日期与分类同步变化")
    func editingUpdatesEveryAffectedDayAndCategory() throws {
        let now = testDate("2026-10-29T12:00:00Z")
        let rig = try TestRig(now: now, dayStartHour: 0)
        try rig.controller.saveCategory(id: nil, name: "数学")
        try rig.controller.saveCategory(id: nil, name: "英语")
        let mathID = try #require(rig.controller.snapshot.categories.first { $0.name == "数学" }?.id)
        let englishID = try #require(rig.controller.snapshot.categories.first { $0.name == "英语" }?.id)
        let firstDay = testDate("2026-10-28T23:40:00Z")
        let secondDay = testDate("2026-10-29T00:00:00Z")
        try rig.controller.saveSession(id: nil, draft: SessionDraft(title: "导数练习", categoryID: mathID, ranges: [
            TimeRange(start: firstDay, end: secondDay.addingTimeInterval(20 * 60)),
            TimeRange(start: secondDay.addingTimeInterval(40 * 60), end: secondDay.addingTimeInterval(50 * 60))
        ]))
        let manual = try #require(rig.controller.snapshot.sessions.first)
        #expect(manual.source == .manual)
        #expect(manual.segments.count == 2)
        #expect(manual.segments.allSatisfy { $0.source == .manual })
        #expect(summary(rig, on: firstDay).total == 20 * 60)
        #expect(summary(rig, on: secondDay).total == 30 * 60)

        try rig.controller.saveSession(id: manual.id, draft: SessionDraft(title: "阅读修正", categoryID: englishID, note: "完成两页", ranges: [
            TimeRange(start: firstDay.addingTimeInterval(10 * 60), end: secondDay.addingTimeInterval(10 * 60))
        ]))
        let edited = try #require(rig.controller.snapshot.sessions.first)
        #expect(edited.id == manual.id)
        #expect(edited.isEdited)
        #expect(edited.segments.allSatisfy { $0.isEdited })
        #expect(edited.note == "完成两页")
        #expect(summary(rig, on: firstDay).total == 10 * 60)
        #expect(summary(rig, on: secondDay).total == 10 * 60)
        #expect(summary(rig, on: firstDay).categories.first?.categoryID == englishID)
        #expect(summary(rig, on: secondDay).categories.first?.categoryID == englishID)
        #expect(summary(rig, on: secondDay).categories.allSatisfy { $0.categoryID != mathID })

        try rig.controller.deleteSession(id: edited.id)
        #expect(summary(rig, on: firstDay).total == 0)
        #expect(summary(rig, on: secondDay).total == 0)
        #expect(rig.store.snapshot.sessions.isEmpty)
    }

    @Test("拒绝重叠、未来、零时长、逆序、空标题与无效分类", arguments: ["overlap", "selfOverlap", "future", "zero", "reverse", "emptyTitle", "missingCategory"])
    func invalidDraftPreservesSavedData(kind: String) throws {
        let rig = try TestRig()
        let now = rig.clock.read().wall
        let start = now.addingTimeInterval(-3_600)
        try rig.controller.saveSession(id: nil, draft: SessionDraft(title: "已有记录", categoryID: nil, ranges: [
            TimeRange(start: start, end: start.addingTimeInterval(600))
        ]))
        var draft = SessionDraft(title: "新记录", categoryID: nil, ranges: [
            TimeRange(start: start.addingTimeInterval(1_200), end: start.addingTimeInterval(1_800))
        ])
        switch kind {
        case "overlap": draft.ranges = [TimeRange(start: start.addingTimeInterval(300), end: start.addingTimeInterval(900))]
        case "selfOverlap": draft.ranges.append(TimeRange(start: start.addingTimeInterval(1_500), end: start.addingTimeInterval(2_000)))
        case "future": draft.ranges = [TimeRange(start: now, end: now.addingTimeInterval(60))]
        case "zero": draft.ranges = [TimeRange(start: start, end: start)]
        case "reverse": draft.ranges = [TimeRange(start: start.addingTimeInterval(60), end: start)]
        case "emptyTitle": draft.title = " \n\t "
        default: draft.categoryID = UUID()
        }
        let before = rig.controller.snapshot
        #expect(throws: FocusDeskError.self) { try rig.controller.saveSession(id: nil, draft: draft) }
        #expect(rig.controller.snapshot == before)
        #expect(rig.store.snapshot == before)
    }

    @Test("运行记录必须先暂停再编辑")
    func runningSessionCannotBeEditedOrDeleted() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        rig.clock.advance(60)
        let id = try #require(rig.controller.currentSession?.id)
        let before = rig.controller.snapshot
        let draft = SessionDraft(title: "修正", categoryID: nil, ranges: [
            TimeRange(start: rig.clock.read().wall.addingTimeInterval(-60), end: rig.clock.read().wall)
        ])
        #expect(throws: FocusDeskError.self) { try rig.controller.saveSession(id: id, draft: draft) }
        #expect(throws: FocusDeskError.self) { try rig.controller.deleteSession(id: id) }
        #expect(rig.controller.snapshot == before)

        try rig.controller.pause()
        try rig.controller.saveSession(id: id, draft: draft)
        #expect(rig.controller.currentSession?.status == .paused)
        #expect(rig.controller.currentSession?.isEdited == true)
        #expect(rig.controller.currentSession?.title == "修正")
    }

    @Test("相接片段合法，边界上的同一分钟不会重复计算")
    func adjacentRangesAreAllowed() throws {
        let rig = try TestRig()
        let start = rig.clock.read().wall.addingTimeInterval(-120)
        try rig.controller.saveSession(id: nil, draft: SessionDraft(title: "补记", categoryID: nil, ranges: [
            TimeRange(start: start, end: start.addingTimeInterval(60)),
            TimeRange(start: start.addingTimeInterval(60), end: start.addingTimeInterval(120))
        ]))
        #expect(summary(rig, on: start).total == 120)
        try SnapshotValidator.validate(rig.store.snapshot, now: rig.clock.read().wall)
    }

    @Test("分类重命名和归档保留历史关联，同名分类被拒绝")
    func categoriesKeepStableIdentity() throws {
        let rig = try TestRig()
        try rig.controller.saveCategory(id: nil, name: "  数学  ")
        let category = try #require(rig.controller.snapshot.categories.first)
        #expect(category.name == "数学")
        try rig.controller.start(title: "导数练习", categoryID: category.id)
        rig.clock.advance(60)
        try rig.controller.end()
        try rig.controller.saveCategory(id: category.id, name: "高等数学")
        try rig.controller.archiveCategory(id: category.id)
        #expect(rig.controller.snapshot.categories.first?.id == category.id)
        #expect(rig.controller.snapshot.categories.first?.isArchived == true)
        #expect(rig.controller.snapshot.sessions.first?.categoryID == category.id)
        #expect(summary(rig, on: rig.clock.read().wall).categories.first?.name == "高等数学")
        #expect(summary(rig, on: rig.clock.read().wall).total == 60)
        #expect(throws: FocusDeskError.self) { try rig.controller.saveCategory(id: nil, name: " 高等数学 ") }
    }

    @Test("补充进展不会改变计时时长或强制完成任务")
    func optionalNotePreservesSessionTiming() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "导数练习", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.end()
        let session = try #require(rig.controller.snapshot.sessions.first)
        #expect(session.note.isEmpty)
        try rig.controller.updateNote(id: session.id, note: "写完第一题")
        let updated = try #require(rig.controller.snapshot.sessions.first)
        #expect(updated.note == "写完第一题")
        #expect(updated.segments == session.segments)
        #expect(updated.status == .ended)
        #expect(TimeMath.duration(of: updated, at: rig.clock.read().wall) == 60)
    }

    @Test("备注基线拒绝同一时刻保存的新值，空字符串也是有效基线", arguments: ["", "原有备注"])
    func staleNoteBaselineDoesNotWrite(baseline: String) throws {
        let rig = try TestRig()
        try rig.controller.start(title: "数学", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.end()
        let session = try #require(rig.controller.snapshot.sessions.first)
        try rig.controller.updateNote(id: session.id, note: baseline)
        try rig.controller.updateNote(id: session.id, note: "其他入口的新备注", expectedNote: baseline)
        let saved = rig.store.snapshot
        let attempts = rig.store.saveAttempts
        #expect(saved.sessions.first?.updatedAt == session.updatedAt)
        #expect(throws: FocusDeskError.self) {
            try rig.controller.updateNote(id: session.id, note: "过期草稿", expectedNote: baseline)
        }
        #expect(rig.store.saveAttempts == attempts)
        #expect(rig.controller.snapshot == saved)
        #expect(rig.store.snapshot == saved)
    }

    @Test("仅比较备注基线，允许记录元数据变化并保留其他记录")
    func noteBaselinePreservesUnrelatedEdits() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "数学", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.end()
        let session = try #require(rig.controller.snapshot.sessions.first)
        let endedAt = try #require(session.endedAt)
        rig.clock.advance(30)
        try rig.controller.saveSession(id: session.id, draft: SessionDraft(
            title: "工作台修正标题", categoryID: nil, note: session.note,
            ranges: [TimeRange(start: session.createdAt.addingTimeInterval(10), end: endedAt)]))
        try rig.controller.saveSession(id: nil, draft: SessionDraft(
            title: "另一条记录", categoryID: nil, note: "独立备注",
            ranges: [TimeRange(start: endedAt, end: rig.clock.read().wall)]))
        var expected = try #require(rig.controller.snapshot.sessions.first { $0.id == session.id })
        let other = try #require(rig.controller.snapshot.sessions.first { $0.id != session.id })
        #expect(expected.updatedAt != session.updatedAt)
        rig.clock.advance(10)
        try rig.controller.updateNote(id: session.id, note: "新进展", expectedNote: session.note)
        expected.note = "新进展"
        expected.updatedAt = rig.clock.read().wall
        #expect(rig.controller.snapshot.sessions.first { $0.id == session.id } == expected)
        #expect(rig.controller.snapshot.sessions.first { $0.id == other.id } == other)
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    private func summary(_ rig: TestRig, on day: Date) -> DailySummary {
        TimeMath.summary(snapshot: rig.controller.snapshot, on: day, now: rig.clock.read().wall)
    }
}
