/**
 * [INPUT]: 依赖浮窗结束状态、可控时钟与失败存储。
 * [OUTPUT]: 验证提示过期、编辑保留及备注保存失败后的重试。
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
