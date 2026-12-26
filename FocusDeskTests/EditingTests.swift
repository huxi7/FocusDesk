/**
 * [INPUT]: 依赖可控时钟、记录基线、草稿、失败存储与临时 SQLite 库。
 * [OUTPUT]: 验证单字段修改、计时检查点、整条记录冲突、补记与分类汇总。
 * [POS]: 覆盖浮窗和工作台共享的编辑边界与持久化结果。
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
        try rig.controller.saveSession(expected: nil, draft: SessionDraft(title: "导数练习", categoryID: mathID, ranges: [
            TimeRange(start: firstDay, end: secondDay.addingTimeInterval(20 * 60)),
            TimeRange(start: secondDay.addingTimeInterval(40 * 60), end: secondDay.addingTimeInterval(50 * 60))
        ]))
        let manual = try #require(rig.controller.snapshot.sessions.first)
        #expect(manual.source == .manual)
        #expect(manual.segments.count == 2)
        #expect(manual.segments.allSatisfy { $0.source == .manual })
        #expect(summary(rig, on: firstDay).total == 20 * 60)
        #expect(summary(rig, on: secondDay).total == 30 * 60)

        try rig.controller.saveSession(expected: manual, draft: SessionDraft(title: "阅读修正", categoryID: englishID, note: "完成两页", ranges: [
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

        try rig.controller.deleteSession(expected: edited)
        #expect(summary(rig, on: firstDay).total == 0)
        #expect(summary(rig, on: secondDay).total == 0)
        #expect(rig.store.snapshot.sessions.isEmpty)
    }

    @Test("拒绝重叠、未来、零时长、逆序、空标题与无效分类", arguments: ["overlap", "selfOverlap", "future", "zero", "reverse", "emptyTitle", "missingCategory"])
    func invalidDraftPreservesSavedData(kind: String) throws {
        let rig = try TestRig()
        let now = rig.clock.read().wall
        let start = now.addingTimeInterval(-3_600)
        try rig.controller.saveSession(expected: nil, draft: SessionDraft(title: "已有记录", categoryID: nil, ranges: [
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
        #expect(throws: FocusDeskError.self) { try rig.controller.saveSession(expected: nil, draft: draft) }
        #expect(rig.controller.snapshot == before)
        #expect(rig.store.snapshot == before)
    }

    @Test("运行记录必须先暂停再编辑片段或删除")
    func runningSessionCannotReplaceIntervalsOrDelete() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        rig.clock.advance(60)
        let running = try #require(rig.controller.currentSession)
        let before = rig.controller.snapshot
        let draft = SessionDraft(title: "修正", categoryID: nil, ranges: [
            TimeRange(start: rig.clock.read().wall.addingTimeInterval(-60), end: rig.clock.read().wall)
        ])
        #expect(throws: FocusDeskError.self) { try rig.controller.saveSession(expected: running, draft: draft) }
        #expect(throws: FocusDeskError.self) { try rig.controller.deleteSession(expected: running) }
        #expect(rig.controller.snapshot == before)

        try rig.controller.pause()
        let paused = try #require(rig.controller.currentSession)
        try rig.controller.saveSession(expected: paused, draft: draft)
        #expect(rig.controller.currentSession?.status == .paused)
        #expect(rig.controller.currentSession?.isEdited == true)
        #expect(rig.controller.currentSession?.title == "修正")
    }

    @Test("跨日计时改名与改分类保留全部片段、备注及后续 SQLite 检查点")
    func inlineChangesPreserveTimerAcrossDays() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let start = testDate("2026-10-28T03:59:00Z")
        let clock = TestClock(now: start)
        let store = try SQLiteSessionStore(url: url)
        try store.save(.empty(now: start, timeZone: TimeZone(secondsFromGMT: 0)!))
        let controller = try SessionController(store: store, clock: clock)
        try controller.saveCategory(id: nil, name: "数学")
        let math = try #require(controller.snapshot.categories.first?.id)
        try FocusPlanController(workspace: controller.workspace, now: { clock.read().wall })
            .saveGoal(DailyGoal(categoryIDs: [math]))
        try controller.start(title: "习题", categoryID: nil)
        clock.advance(80)
        try controller.pause()
        let paused = try #require(controller.currentSession)
        let pauseCheckpoint = controller.snapshot.recovery
        #expect(controller.todayTotals(at: controller.now).goal == 0)
        try controller.updateCurrentCategory(id: paused.id, categoryID: math, expectedCategoryID: nil)
        #expect(controller.todayTotals(at: controller.now).goal == 20)
        #expect(controller.currentSession?.segments == paused.segments)
        #expect(controller.snapshot.recovery == pauseCheckpoint)
        #expect(try SQLiteSessionStore(url: url).load() == controller.snapshot)

        clock.advance(10)
        try controller.resume()
        clock.advance(30)
        try controller.checkpoint()
        let running = try #require(controller.currentSession)
        let runningCheckpoint = try #require(controller.snapshot.recovery)
        try controller.updateNote(id: running.id, note: "第 7 题")
        try controller.updateCurrentTitle(id: running.id, title: "  导数练习  ", expectedTitle: running.title)
        try controller.updateCurrentCategory(id: running.id, categoryID: nil, expectedCategoryID: math)
        #expect(controller.todayTotals(at: controller.now).goal == 0)
        try controller.updateCurrentCategory(id: running.id, categoryID: math, expectedCategoryID: nil)
        #expect(controller.todayTotals(at: controller.now).goal == 50)
        let previous = TimeMath.summary(snapshot: controller.snapshot, on: start, now: controller.now)
        #expect(previous.categories.first?.categoryID == math)
        #expect(previous.total == 60)
        #expect(controller.snapshot.recovery == runningCheckpoint)
        clock.advance(30)
        try controller.checkpoint()
        let reopened = try SQLiteSessionStore(url: url).load()
        #expect(reopened == controller.snapshot)
        #expect(reopened.recovery?.lastConfirmedAt == controller.now)
        #expect(reopened.recovery?.runID == runningCheckpoint.runID)
        #expect(reopened.recovery?.segmentID == runningCheckpoint.segmentID)
        let saved = try #require(reopened.sessions.first)
        #expect(saved.title == "导数练习")
        #expect(saved.note == "第 7 题")
        #expect(saved.status == .running)
        #expect(saved.segments == running.segments)
        #expect(TimeMath.duration(of: saved, at: controller.now) == 140)
    }

    @Test("单字段编辑拒绝旧值、旧事项、无效输入与新增归档分类，原值不写盘")
    func inlineChangesCheckOnlyTheirOwnField() throws {
        let rig = try TestRig()
        let controller = rig.controller
        try controller.saveCategory(id: nil, name: "数学")
        let math = try #require(controller.snapshot.categories.first?.id)
        try controller.start(title: "阅读", categoryID: nil)
        let id = try #require(controller.currentSession?.id)
        try controller.updateCurrentTitle(id: id, title: "刷题", expectedTitle: "阅读")
        try controller.updateCurrentCategory(id: id, categoryID: math, expectedCategoryID: nil)
        try controller.archiveCategory(id: math)
        let before = controller.snapshot
        let attempts = rig.store.saveAttempts
        try controller.updateCurrentTitle(id: id, title: " 刷题 ", expectedTitle: "刷题")
        try controller.updateCurrentCategory(id: id, categoryID: math, expectedCategoryID: math)
        #expect(throws: FocusDeskError.self) {
            try controller.updateCurrentTitle(id: id, title: "旧草稿", expectedTitle: "阅读")
        }
        #expect(throws: FocusDeskError.self) {
            try controller.updateCurrentCategory(id: id, categoryID: nil, expectedCategoryID: nil)
        }
        #expect(throws: FocusDeskError.self) {
            try controller.updateCurrentTitle(id: id, title: "   ", expectedTitle: "刷题")
        }
        #expect(throws: FocusDeskError.self) {
            try controller.updateCurrentCategory(id: id, categoryID: UUID(), expectedCategoryID: math)
        }
        #expect(controller.snapshot == before)
        #expect(rig.store.saveAttempts == attempts)

        try controller.switchSession(title: "刷题", categoryID: nil)
        let current = try #require(controller.currentSession)
        let switched = controller.snapshot
        #expect(throws: FocusDeskError.self) {
            try controller.updateCurrentTitle(id: id, title: "新标题", expectedTitle: current.title)
        }
        #expect(throws: FocusDeskError.self) {
            try controller.updateCurrentCategory(id: current.id, categoryID: math, expectedCategoryID: nil)
        }
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) {
            try controller.updateCurrentTitle(id: current.id, title: "新标题", expectedTitle: current.title)
        }
        #expect(controller.snapshot == switched)
        #expect(rig.store.snapshot == switched)
    }

    @Test("旧草稿及删除确认不能覆盖新片段、同一时刻的字段修改或已删除记录",
          arguments: ["interval", "title", "category", "note", "deleted"])
    func staleRecordRejectsSaveAndDelete(change: String) throws {
        let rig = try TestRig()
        let controller = rig.controller
        try controller.saveCategory(id: nil, name: "数学")
        let math = try #require(controller.snapshot.categories.first?.id)
        try controller.start(title: "阅读", categoryID: nil)
        rig.clock.advance(3_600)
        try controller.pause()
        let original = try #require(controller.currentSession)
        let draft = SessionDraft(title: "工作台草稿", categoryID: nil, ranges: [
            TimeRange(id: original.segments[0].id, start: original.createdAt, end: controller.now)
        ])
        switch change {
        case "interval":
            try controller.resume()
            rig.clock.advance(1_200)
            try controller.pause()
            let paused = try #require(controller.currentSession)
            #expect(TimeMath.duration(of: paused, at: controller.now) == 4_800)
        case "title":
            try controller.updateCurrentTitle(id: original.id, title: "新标题", expectedTitle: original.title)
        case "category":
            try controller.updateCurrentCategory(id: original.id, categoryID: math, expectedCategoryID: nil)
        case "note":
            try controller.updateNote(id: original.id, note: "新备注")
        default:
            try controller.deleteSession(expected: original)
        }
        let saved = controller.snapshot
        let attempts = rig.store.saveAttempts
        #expect(throws: FocusDeskError.self) { try controller.saveSession(expected: original, draft: draft) }
        #expect(throws: FocusDeskError.self) { try controller.deleteSession(expected: original) }
        #expect(rig.store.saveAttempts == attempts)
        #expect(controller.snapshot == saved)
        #expect(rig.store.snapshot == saved)
    }

    @Test("整条编辑保留原片段身份、来源与暂停后的实际结束时间，新增片段为手工来源")
    func recordEditsPreserveIntervalIdentity() throws {
        let rig = try TestRig()
        let controller = rig.controller
        try controller.start(title: "原名称", categoryID: nil)
        rig.clock.advance(60)
        try controller.pause()
        let end = controller.now
        rig.clock.advance(60)
        try controller.end()
        let original = try #require(controller.snapshot.sessions.first)
        let first = try #require(original.segments.first)
        var draft = SessionDraft(title: "修正名称", categoryID: nil, ranges: [
            TimeRange(id: first.id, start: first.startedAt, end: end)
        ])
        try controller.saveCategory(id: nil, name: "无关改动")
        try controller.saveSession(expected: original, draft: draft)
        let renamed = try #require(controller.snapshot.sessions.first)
        #expect(renamed.segments == original.segments)
        #expect(renamed.endedAt == original.endedAt)
        draft.ranges[0].start.addTimeInterval(5)
        draft.ranges.append(TimeRange(start: end.addingTimeInterval(10), end: controller.now))
        try controller.saveSession(expected: renamed, draft: draft)
        let edited = try #require(controller.snapshot.sessions.first)
        #expect(edited.segments.map(\.id) == draft.ranges.map(\.id))
        #expect(edited.segments.map(\.source) == [.timer, .manual])
        #expect(edited.segments.allSatisfy { $0.isEdited })
        draft.title = "仅修改标题"
        try controller.saveSession(expected: edited, draft: draft)
        #expect(controller.snapshot.sessions.first?.segments == edited.segments)
    }

    @Test("相接片段合法，边界上的同一分钟不会重复计算")
    func adjacentRangesAreAllowed() throws {
        let rig = try TestRig()
        let start = rig.clock.read().wall.addingTimeInterval(-120)
        try rig.controller.saveSession(expected: nil, draft: SessionDraft(title: "补记", categoryID: nil, ranges: [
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
        try rig.controller.saveSession(expected: session, draft: SessionDraft(
            title: "工作台修正标题", categoryID: nil, note: session.note,
            ranges: [TimeRange(start: session.createdAt.addingTimeInterval(10), end: endedAt)]))
        try rig.controller.saveSession(expected: nil, draft: SessionDraft(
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
