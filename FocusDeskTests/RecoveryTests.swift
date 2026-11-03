/**
 * [INPUT]: 依赖持久化检查点、控制器与墙上时钟跳变。
 * [OUTPUT]: 验证离线时间待确认、多段确认和重复重开。
 * [POS]: 恢复验收；未核实区间不进入正式专注汇总。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("异常恢复")
@MainActor
struct RecoveryTests {
    @Test("检查点之后保持待确认，重复重开不扩大区间或重复累计")
    func crashRecoveryIsDurableAndIdempotent() throws {
        let rig = try checkpointedRig()
        let reopenTime = testDate("2026-10-28T11:00:00Z")
        let reopened = try SessionController(store: rig.store, clock: TestClock(now: reopenTime))
        let recovery = try #require(reopened.snapshot.recovery)
        let session = try #require(reopened.currentSession)
        #expect(reopened.isRecovering)
        #expect(session.status == .paused)
        #expect(TimeMath.duration(of: session, at: reopenTime) == 20 * 60)
        #expect(recovery.pendingStart == testDate("2026-10-28T10:20:00Z"))
        #expect(recovery.pendingEnd == reopenTime)
        #expect(TimeMath.summary(snapshot: reopened.snapshot, on: reopenTime, now: reopenTime).total == 20 * 60)
        #expect(throws: FocusDeskError.self) { try reopened.start(title: "禁止越过恢复", categoryID: nil) }
        #expect(throws: FocusDeskError.self) { try reopened.resume() }

        try reopened.prepareToQuit()
        let reopenedAgain = try SessionController(store: rig.store, clock: TestClock(now: reopenTime.addingTimeInterval(3_600)))
        #expect(reopenedAgain.isRecovering)
        #expect(reopenedAgain.snapshot.recovery?.pendingStart == recovery.pendingStart)
        #expect(reopenedAgain.snapshot.recovery?.pendingEnd == recovery.pendingEnd)
        #expect(TimeMath.duration(of: try #require(reopenedAgain.currentSession), at: reopenTime) == 20 * 60)
        #expect(reopenedAgain.currentSession?.segments.count == 1)
    }

    @Test("待确认区间能拆成两段，确认后仍保持暂停")
    func recoveryAcceptsMultipleRangesAndDoesNotCountGaps() throws {
        let rig = try checkpointedRig()
        let now = testDate("2026-10-28T11:00:00Z")
        let controller = try SessionController(store: rig.store, clock: TestClock(now: now))
        try controller.resolveRecovery(ranges: [
            TimeRange(start: testDate("2026-10-28T10:20:00Z"), end: testDate("2026-10-28T10:30:00Z")),
            TimeRange(start: testDate("2026-10-28T10:40:00Z"), end: testDate("2026-10-28T10:50:00Z"))
        ])
        let session = try #require(controller.currentSession)
        #expect(!controller.isRecovering)
        #expect(session.status == .paused)
        #expect(session.segments.count == 3)
        #expect(TimeMath.duration(of: session, at: now) == 40 * 60)
        #expect(session.segments.allSatisfy { $0.endedAt != nil })
        #expect(controller.snapshot.recovery?.isPending != true)

        let reopen = try SessionController(store: rig.store, clock: TestClock(now: now.addingTimeInterval(3_600)))
        #expect(!reopen.isRecovering)
        #expect(TimeMath.duration(of: try #require(reopen.currentSession), at: now) == 40 * 60)
        #expect(reopen.currentSession?.segments.count == 3)
    }

    @Test("排除待确认区间保留检查点事实")
    func excludingRecoveryCountsOnlyConfirmedWork() throws {
        let rig = try checkpointedRig()
        let now = testDate("2026-10-28T11:00:00Z")
        let controller = try SessionController(store: rig.store, clock: TestClock(now: now))
        try controller.resolveRecovery(ranges: [])
        #expect(!controller.isRecovering)
        #expect(controller.currentSession?.status == .paused)
        #expect(TimeMath.duration(of: try #require(controller.currentSession), at: now) == 20 * 60)
        let before = controller.snapshot
        try controller.resolveRecovery(ranges: [])
        #expect(controller.snapshot == before)
    }

    @Test("尚无已运行检查点时，不制造零时长片段")
    func crashBeforeFirstCheckpointHasNoConfirmedDuration() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        let now = rig.clock.read().wall.addingTimeInterval(60)
        let reopened = try SessionController(store: rig.store, clock: TestClock(now: now))
        #expect(reopened.isRecovering)
        let session = try #require(reopened.currentSession)
        #expect(session.segments.isEmpty)
        #expect(TimeMath.duration(of: session, at: now) == 0)
        try SnapshotValidator.validate(reopened.snapshot, now: now)
    }

    @Test("重叠、越界和零时长恢复片段不会改变数据", arguments: ["overlap", "outside", "zero", "future"])
    func invalidRecoveryIsRejected(kind: String) throws {
        let rig = try checkpointedRig()
        let now = testDate("2026-10-28T11:00:00Z")
        let controller = try SessionController(store: rig.store, clock: TestClock(now: now))
        let start = testDate("2026-10-28T10:20:00Z")
        let ranges: [TimeRange]
        switch kind {
        case "overlap":
            ranges = [TimeRange(start: start, end: start.addingTimeInterval(600)), TimeRange(start: start.addingTimeInterval(300), end: start.addingTimeInterval(900))]
        case "outside": ranges = [TimeRange(start: start.addingTimeInterval(-60), end: start.addingTimeInterval(60))]
        case "zero": ranges = [TimeRange(start: start, end: start)]
        default: ranges = [TimeRange(start: now, end: now.addingTimeInterval(60))]
        }
        let before = controller.snapshot
        #expect(throws: FocusDeskError.self) { try controller.resolveRecovery(ranges: ranges) }
        #expect(controller.snapshot == before)
        #expect(rig.store.snapshot == before)
    }

    @Test("墙上时间明显前跳或回拨进入核对，不产生负数或巨量时长", arguments: [7_200.0, -7_200.0])
    func wallClockJumpRequiresConfirmation(offset: TimeInterval) throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.checkpoint()
        rig.clock.advance(30)
        rig.clock.jumpWall(by: offset)
        try? rig.controller.checkpoint()
        #expect(rig.controller.isRecovering)
        let session = try #require(rig.controller.currentSession)
        let duration = TimeMath.duration(of: session, at: rig.clock.read().wall)
        #expect(session.status == .paused)
        #expect(duration >= 60)
        #expect(duration <= 90)
        #expect(session.segments.allSatisfy { segment in
            guard let end = segment.endedAt else { return false }
            return segment.startedAt < end
        })
        try SnapshotValidator.validate(rig.store.snapshot, now: SnapshotValidator.evidenceDate(rig.store.snapshot, now: rig.clock.read().wall))
    }

    @Test("失败的检查点不能充当最后成功确认时刻")
    func failedCheckpointDoesNotConfirmUnsavedTime() throws {
        let rig = try checkpointedRig()
        let confirmed = rig.clock.read().wall
        rig.clock.advance(10 * 60)
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try rig.controller.checkpoint() }
        #expect(rig.store.snapshot.recovery?.lastConfirmedAt == confirmed)
        rig.store.failSaves = false
        let now = testDate("2026-10-28T11:00:00Z")
        let reopened = try SessionController(store: rig.store, clock: TestClock(now: now))
        #expect(reopened.snapshot.recovery?.pendingStart == confirmed)
        #expect(TimeMath.duration(of: try #require(reopened.currentSession), at: now) == 20 * 60)
    }

    @Test("重开时恢复保存失败保留原始开放片段，再次尝试可恢复")
    func failedRecoverySetupDoesNotLoseOriginalEvidence() throws {
        let rig = try checkpointedRig()
        let before = rig.store.snapshot
        let now = testDate("2026-10-28T11:00:00Z")
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try SessionController(store: rig.store, clock: TestClock(now: now)) }
        #expect(rig.store.snapshot == before)
        rig.store.failSaves = false
        let reopened = try SessionController(store: rig.store, clock: TestClock(now: now))
        #expect(reopened.isRecovering)
        #expect(reopened.currentSession?.segments.count == 1)
        #expect(TimeMath.duration(of: try #require(reopened.currentSession), at: now) == 20 * 60)
    }

    @Test("确认保存失败继续展示待确认，重试不会重复添加时间")
    func failedResolutionRemainsRecoverable() throws {
        let rig = try checkpointedRig()
        let now = testDate("2026-10-28T11:00:00Z")
        let reopened = try SessionController(store: rig.store, clock: TestClock(now: now))
        let ranges = [TimeRange(start: testDate("2026-10-28T10:20:00Z"), end: testDate("2026-10-28T10:30:00Z"))]
        let before = reopened.snapshot
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try reopened.resolveRecovery(ranges: ranges) }
        #expect(reopened.isRecovering)
        #expect(reopened.snapshot == before)
        #expect(rig.store.snapshot == before)
        rig.store.failSaves = false
        try reopened.resolveRecovery(ranges: ranges)
        #expect(!reopened.isRecovering)
        #expect(reopened.currentSession?.segments.count == 2)
        #expect(TimeMath.duration(of: try #require(reopened.currentSession), at: now) == 30 * 60)
    }

    private func checkpointedRig() throws -> TestRig {
        let rig = try TestRig()
        try rig.controller.start(title: "导数练习", categoryID: nil)
        rig.clock.advance(20 * 60)
        try rig.controller.checkpoint()
        return rig
    }
}
