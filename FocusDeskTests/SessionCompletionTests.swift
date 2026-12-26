/**
 * [INPUT]: 依赖浮窗结束状态、可控时钟与失败存储。
 * [OUTPUT]: 验证提示过期、失败重试、备注冲突与明确重新载入。
 * [POS]: 覆盖短时反馈与持久记录的边界，不访问真实用户数据。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Testing
@testable import FocusDesk

@Suite("浮窗结束反馈")
@MainActor
struct SessionCompletionTests {
    @Test("结束提示过期不改变已保存记录")
    func receiptExpires() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "数学", categoryID: nil)
        rig.clock.advance(60)
        let session = try #require(rig.controller.currentSession)
        try rig.controller.end()
        let saved = rig.store.snapshot
        let completion = SessionCompletion()
        completion.show(session)
        completion.expire()
        #expect(completion.sessionID == nil)
        #expect(rig.store.snapshot == saved)
    }

    @Test("编辑期间计时到期或关闭浮窗都保留备注草稿")
    func editingSurvivesExpiration() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "数学", categoryID: nil)
        let session = try #require(rig.controller.currentSession)
        let completion = SessionCompletion()
        completion.show(session)
        completion.beginEditing()
        completion.note = "从第二题继续"
        completion.expire()
        #expect(completion.sessionID == session.id)
        #expect(completion.isEditing)
        #expect(completion.note == "从第二题继续")
        completion.clear()
        #expect(completion.sessionID == nil)
        #expect(!completion.isEditing)
    }

    @Test("旧草稿拒绝覆盖其他入口的新备注，重复保存仍保留草稿", arguments: [false, true])
    func staleDraftPreservesNewerNote(afterFailedSave: Bool) throws {
        let rig = try TestRig()
        try rig.controller.start(title: "数学", categoryID: nil)
        rig.clock.advance(60)
        let id = try #require(rig.controller.currentSession?.id)
        try rig.controller.updateNote(id: id, note: "结束时的备注")
        let session = try #require(rig.controller.currentSession)
        try rig.controller.end()
        let completion = SessionCompletion()
        completion.show(session)
        completion.beginEditing()
        completion.note = "浮窗中的旧草稿"
        if afterFailedSave {
            rig.store.failSaves = true
            completion.save(using: rig.controller)
            #expect(completion.isEditing)
            #expect(completion.note == "浮窗中的旧草稿")
            rig.store.failSaves = false
        }
        let ended = try #require(rig.controller.snapshot.sessions.first)
        try rig.controller.saveSession(expected: ended, draft: SessionDraft(
            title: "工作台修正的标题", categoryID: nil, note: "工作台新备注",
            ranges: [TimeRange(start: session.createdAt, end: rig.clock.read().wall)]))
        let saved = rig.store.snapshot
        let attempts = rig.store.saveAttempts
        #expect(completion.hasConflict(using: rig.controller))
        #expect(completion.note == "浮窗中的旧草稿")
        completion.save(using: rig.controller)
        completion.save(using: rig.controller)
        completion.expire()
        #expect(completion.sessionID == id)
        #expect(completion.isEditing)
        #expect(completion.note == "浮窗中的旧草稿")
        #expect(completion.hasConflict(using: rig.controller))
        #expect(rig.controller.errorMessage != nil)
        #expect(rig.store.saveAttempts == attempts)
        #expect(rig.controller.snapshot == saved)
        #expect(rig.store.snapshot == saved)
    }

    @Test("明确重新载入才替换草稿和基线，后续冲突仍受保护")
    func explicitReloadRebasesDraft() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "数学", categoryID: nil)
        rig.clock.advance(60)
        let session = try #require(rig.controller.currentSession)
        try rig.controller.end()
        let completion = SessionCompletion()
        completion.show(session)
        completion.beginEditing()
        completion.note = "尚未保存的草稿"
        try rig.controller.updateNote(id: session.id, note: "其他入口的新备注")
        completion.save(using: rig.controller)
        #expect(completion.note == "尚未保存的草稿")
        let saved = rig.store.snapshot
        let attempts = rig.store.saveAttempts
        completion.reload(using: rig.controller)
        #expect(completion.sessionID == session.id)
        #expect(completion.isEditing)
        #expect(completion.note == "其他入口的新备注")
        #expect(!completion.hasConflict(using: rig.controller))
        #expect(rig.controller.errorMessage == nil)
        #expect(rig.store.saveAttempts == attempts)
        #expect(rig.store.snapshot == saved)
        completion.note = "基于最新备注继续编辑"
        try rig.controller.updateNote(id: session.id, note: "再次从其他入口保存")
        completion.save(using: rig.controller)
        #expect(completion.isEditing)
        #expect(completion.note == "基于最新备注继续编辑")
        #expect(completion.hasConflict(using: rig.controller))
        #expect(rig.store.snapshot.sessions.first?.note == "再次从其他入口保存")
        completion.reload(using: rig.controller)
        #expect(completion.note == "再次从其他入口保存")
        completion.note = "确认最新版本后保存"
        completion.save(using: rig.controller)
        #expect(completion.sessionID == nil)
        #expect(!completion.isEditing)
        #expect(rig.controller.errorMessage == nil)
        #expect(rig.store.snapshot.sessions.first?.note == "确认最新版本后保存")
        #expect(rig.store.snapshot.sessions.first?.segments == saved.sessions.first?.segments)
    }

    @Test("记录删除后保存或重新载入均保留草稿，不重新创建记录")
    func deletedRecordPreservesDraft() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "数学", categoryID: nil)
        rig.clock.advance(60)
        let session = try #require(rig.controller.currentSession)
        try rig.controller.end()
        let completion = SessionCompletion()
        completion.show(session)
        completion.beginEditing()
        completion.note = "仍需保留的草稿"
        let ended = try #require(rig.controller.snapshot.sessions.first)
        try rig.controller.deleteSession(expected: ended)
        let saved = rig.store.snapshot
        let attempts = rig.store.saveAttempts
        completion.save(using: rig.controller)
        completion.reload(using: rig.controller)
        #expect(completion.sessionID == session.id)
        #expect(completion.isEditing)
        #expect(completion.note == "仍需保留的草稿")
        #expect(rig.controller.errorMessage != nil)
        #expect(rig.store.saveAttempts == attempts)
        #expect(rig.controller.snapshot == saved)
        #expect(rig.store.snapshot == saved)
    }

    @Test("保存失败保留输入，重试只更新目标记录备注")
    func noteRetry() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "数学", categoryID: nil)
        rig.clock.advance(60)
        let session = try #require(rig.controller.currentSession)
        try rig.controller.end()
        let segments = rig.controller.snapshot.sessions[0].segments
        let completion = SessionCompletion()
        completion.show(session)
        completion.beginEditing()
        completion.note = "已完成第一题"
        rig.store.failSaves = true
        completion.save(using: rig.controller)
        #expect(completion.isEditing)
        #expect(completion.note == "已完成第一题")
        #expect(rig.store.snapshot.sessions[0].note.isEmpty)
        rig.store.failSaves = false
        completion.save(using: rig.controller)
        #expect(completion.sessionID == nil)
        #expect(rig.store.snapshot.sessions[0].note == "已完成第一题")
        #expect(rig.store.snapshot.sessions[0].segments == segments)
        #expect(rig.controller.currentSession == nil)
    }
}
