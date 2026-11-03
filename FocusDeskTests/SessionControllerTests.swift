/**
 * [INPUT]: 依赖 SessionController、可控时钟与失败存储。
 * [OUTPUT]: 验证计时闭环、单一运行记录与保存失败回滚。
 * [POS]: 状态机验收；断言用户看到的时间与存储一致。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("计时动作")
@MainActor
struct SessionControllerTests {
    @Test("40 分钟专注、暂停 10 分钟、继续 20 分钟只累计 60 分钟")
    func pauseExcludesTimeAndResumeKeepsOneSession() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "导数练习", categoryID: nil)
        let id = try #require(rig.controller.currentSession?.id)
        rig.clock.advance(40 * 60)
        try rig.controller.pause()
        rig.clock.advance(10 * 60)
        #expect(TimeMath.duration(of: try #require(rig.controller.currentSession), at: rig.clock.read().wall) == 40 * 60)
        try rig.controller.resume()
        rig.clock.advance(20 * 60)
        try rig.controller.end()

        let session = try #require(rig.controller.snapshot.sessions.first)
        #expect(rig.controller.snapshot.sessions.count == 1)
        #expect(session.id == id)
        #expect(session.status == .ended)
        #expect(session.segments.count == 2)
        #expect(TimeMath.duration(of: session, at: rig.clock.read().wall) == 60 * 60)
        #expect(session.segments[0].endedAt == session.segments[1].startedAt.addingTimeInterval(-10 * 60))
        #expect(rig.controller.currentSession == nil)
        #expect(rig.controller.snapshot == rig.store.snapshot)
        try SnapshotValidator.validate(rig.store.snapshot, now: rig.clock.read().wall)
    }

    @Test("数学 30、英语 20、数学 40 保留三条记录并汇总数学 70")
    func switchingCreatesRecordsWithoutMergingTitles() throws {
        let rig = try TestRig()
        try rig.controller.saveCategory(id: nil, name: "数学")
        try rig.controller.saveCategory(id: nil, name: "英语")
        let math = try #require(rig.controller.snapshot.categories.first { $0.name == "数学" })
        let english = try #require(rig.controller.snapshot.categories.first { $0.name == "英语" })
        try rig.controller.start(title: "练习", categoryID: math.id)
        rig.clock.advance(30 * 60)
        try rig.controller.switchSession(title: "阅读", categoryID: english.id)
        rig.clock.advance(20 * 60)
        try rig.controller.switchSession(title: "练习", categoryID: math.id)
        rig.clock.advance(40 * 60)
        try rig.controller.end()

        let summary = TimeMath.summary(snapshot: rig.controller.snapshot, on: rig.clock.read().wall, now: rig.clock.read().wall)
        #expect(rig.controller.snapshot.sessions.count == 3)
        #expect(Set(rig.controller.snapshot.sessions.map(\.id)).count == 3)
        #expect(rig.controller.snapshot.sessions.filter { $0.title == "练习" }.count == 2)
        #expect(summary.total == 90 * 60)
        let mathTotal = try #require(summary.categories.first { $0.categoryID == math.id })
        let englishTotal = try #require(summary.categories.first { $0.categoryID == english.id })
        #expect(mathTotal.duration == 4_200.0)
        #expect(englishTotal.duration == 1_200.0)
        try SnapshotValidator.validate(rig.store.snapshot, now: rig.clock.read().wall)
    }

    @Test("重复开始、暂停、继续、结束不能创建额外片段")
    func repeatedActionsPreserveInvariants() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        var before = rig.controller.snapshot
        #expect(throws: FocusDeskError.self) { try rig.controller.start(title: "重复", categoryID: nil) }
        #expect(rig.controller.snapshot == before)
        rig.clock.advance(60)
        try rig.controller.pause()
        before = rig.controller.snapshot
        #expect(throws: FocusDeskError.self) { try rig.controller.pause() }
        #expect(rig.controller.snapshot == before)
        try rig.controller.resume()
        before = rig.controller.snapshot
        #expect(throws: FocusDeskError.self) { try rig.controller.resume() }
        #expect(rig.controller.snapshot == before)
        rig.clock.advance(60)
        try rig.controller.end()
        before = rig.controller.snapshot
        #expect(throws: FocusDeskError.self) { try rig.controller.end() }
        #expect(rig.controller.snapshot == before)
        #expect(rig.store.snapshot.sessions.count == 1)
        #expect(rig.store.snapshot.sessions[0].segments.count == 2)
        try SnapshotValidator.validate(rig.store.snapshot, now: rig.clock.read().wall)
    }

    @Test("正常退出持久化暂停，重开不计入离线时间")
    func cleanQuitRemainsPausedAfterReopening() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        rig.clock.advance(40 * 60)
        try rig.controller.prepareToQuit()
        #expect(rig.store.snapshot.recovery?.cleanExit == true)

        let reopenedClock = TestClock(now: rig.clock.read().wall.addingTimeInterval(3 * 3_600))
        let reopened = try SessionController(store: rig.store, clock: reopenedClock)
        let session = try #require(reopened.currentSession)
        #expect(session.status == .paused)
        #expect(!reopened.isRecovering)
        #expect(session.segments.allSatisfy { $0.endedAt != nil })
        #expect(TimeMath.duration(of: session, at: reopenedClock.read().wall) == 40 * 60)
    }

    @Test("正常睡眠和唤醒累计实际经过时间")
    func equalWallAndContinuousAdvanceDoesNotTriggerRecovery() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        rig.clock.advance(2 * 3_600)
        try rig.controller.checkpoint()
        let session = try #require(rig.controller.currentSession)
        #expect(session.status == .running)
        #expect(!rig.controller.isRecovering)
        #expect(TimeMath.duration(of: session, at: rig.clock.read().wall) == 2 * 3_600)
        #expect(rig.store.snapshot.recovery?.lastConfirmedAt == rig.clock.read().wall)
    }

    @Test("保存失败不显示成功，重试后只生成一次记录")
    func failedStartLeavesDisplayAndStoreUnchanged() throws {
        let rig = try TestRig()
        rig.controller.draftTitle = "保留输入"
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        let succeeded = rig.controller.perform { try rig.controller.start(title: "保留输入", categoryID: nil) }
        #expect(!succeeded)
        #expect(rig.controller.errorMessage?.isEmpty == false)
        #expect(rig.controller.snapshot == before)
        #expect(rig.store.snapshot == before)
        #expect(rig.controller.currentSession == nil)
        #expect(rig.controller.draftTitle == "保留输入")

        rig.store.failSaves = false
        try rig.controller.start(title: "保留输入", categoryID: nil)
        #expect(rig.controller.snapshot.sessions.count == 1)
        #expect(rig.controller.currentSession?.title == "保留输入")
        #expect(rig.controller.draftTitle.isEmpty)
    }

    @Test("继续保存失败保持暂停，重试只添加一个开放片段")
    func failedResumeDoesNotOpenAnUnsavedSegment() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.pause()
        rig.clock.advance(60)
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try rig.controller.resume() }
        #expect(rig.controller.snapshot == before)
        #expect(rig.store.snapshot == before)
        #expect(rig.controller.currentSession?.status == .paused)
        rig.store.failSaves = false
        try rig.controller.resume()
        #expect(rig.controller.currentSession?.segments.count == 2)
        #expect(rig.controller.currentSession?.segments.filter { $0.endedAt == nil }.count == 1)
    }

    @Test("暂停与空闲状态的检查点不触发保存")
    func inactiveCheckpointsDoNotWrite() throws {
        let rig = try TestRig()
        let idleSaves = rig.store.saveAttempts
        for _ in 0..<3 { try rig.controller.checkpoint() }
        #expect(rig.store.saveAttempts == idleSaves)
        try rig.controller.start(title: "专注", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.pause()
        let pausedSaves = rig.store.saveAttempts
        for _ in 0..<3 {
            rig.clock.advance(30)
            try rig.controller.checkpoint()
        }
        #expect(rig.store.saveAttempts == pausedSaves)
    }

    @Test("暂停、结束、切换及退出的保存失败保留原运行记录", arguments: ["pause", "end", "switch", "quit"])
    func failedTransitionDoesNotPublishPartialState(action: String) throws {
        let rig = try TestRig()
        try rig.controller.start(title: "原事项", categoryID: nil)
        rig.clock.advance(90)
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        let transition = {
            switch action {
            case "pause": try rig.controller.pause()
            case "end": try rig.controller.end()
            case "switch": try rig.controller.switchSession(title: "新事项", categoryID: nil)
            default: try rig.controller.prepareToQuit()
            }
        }
        #expect(throws: FocusDeskError.self) { try transition() }
        #expect(rig.controller.snapshot == before)
        #expect(rig.store.snapshot == before)
        #expect(rig.controller.currentSession?.status == .running)
        rig.store.failSaves = false
        try transition()
        #expect(rig.controller.snapshot == rig.store.snapshot)
        #expect(rig.controller.snapshot.sessions.count == (action == "switch" ? 2 : 1))
        try SnapshotValidator.validate(rig.store.snapshot, now: rig.clock.read().wall)
    }
}
