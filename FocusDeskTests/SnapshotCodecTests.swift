/**
 * [INPUT]: 依赖版本化 JSON、完整快照校验与替换入口。
 * [OUTPUT]: 验证导出冻结、坏输入拒绝和替换失败保留。
 * [POS]: 数据交换验收；外部文件无法绕过业务不变量。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("快照与导入")
@MainActor
struct SnapshotCodecTests {
    @Test("带分类、片段和秒精度的快照可完整往返")
    func jsonRoundTripPreservesData() throws {
        let now = testDate("2026-10-28T12:00:00Z")
        var snapshot = validSnapshot(now: now)
        snapshot.sessions[0].note = "核对小数精度"
        snapshot.sessions[0].segments[0].startedAt += 0.125
        snapshot.sessions[0].segments[0].endedAt? += 0.625
        snapshot.sessions[0].endedAt? += 0.625
        snapshot.sessions[0].isEdited = true
        let restored = try SnapshotCodec.decode(SnapshotCodec.encode(snapshot), now: now)
        #expect(restored == snapshot)
    }

    @Test("导出运行副本冻结到快照时刻，真实计时继续")
    func exportingRunningDataDoesNotMutateLiveSession() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        rig.clock.advance(20 * 60)
        let original = rig.controller.snapshot
        let frozen = try SnapshotCodec.frozen(original, at: rig.clock.read().wall)
        #expect(rig.controller.snapshot == original)
        #expect(rig.controller.currentSession?.status == .running)
        #expect(rig.controller.currentSession?.segments.first?.endedAt == nil)
        #expect(frozen.sessions.first?.status == .paused)
        #expect(frozen.sessions.first?.segments.first?.endedAt == rig.clock.read().wall)
        #expect(frozen.recovery?.cleanExit == true)

        let nextDay = rig.clock.read().wall.addingTimeInterval(86_400)
        let restored = try SnapshotCodec.decode(SnapshotCodec.encode(frozen), now: nextDay)
        #expect(restored.sessions.first?.status == .paused)
        #expect(TimeMath.duration(of: try #require(restored.sessions.first), at: nextDay) == 20 * 60)
    }

    @Test("原始运行态导入后保持暂停，不增加导出之后的时间")
    func rawRunningSnapshotIsFrozenOnImport() throws {
        let source = try TestRig()
        try source.controller.start(title: "运行副本", categoryID: nil)
        source.clock.advance(20 * 60)
        try source.controller.checkpoint()
        let importedAt = source.clock.read().wall.addingTimeInterval(86_400)
        let receiver = try TestRig(now: importedAt)
        try receiver.controller.replace(with: source.controller.snapshot)
        let session = try #require(receiver.controller.currentSession)
        #expect(session.status == .paused)
        #expect(!receiver.controller.isRecovering)
        #expect(TimeMath.duration(of: session, at: importedAt) == 20 * 60)
        let reopened = try SessionController(store: receiver.store, clock: TestClock(now: importedAt.addingTimeInterval(3_600)))
        #expect(!reopened.isRecovering)
        #expect(reopened.currentSession?.status == .paused)
    }

    @Test("待确认区间导出再导入仍待确认")
    func backupDoesNotConfirmUnverifiedOfflineTime() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "专注", categoryID: nil)
        rig.clock.advance(20 * 60)
        try rig.controller.checkpoint()
        let now = rig.clock.read().wall.addingTimeInterval(40 * 60)
        let recovered = try SessionController(store: rig.store, clock: TestClock(now: now))
        let frozen = try SnapshotCodec.frozen(recovered.snapshot, at: now)
        let restored = try SnapshotCodec.decode(SnapshotCodec.encode(frozen), now: now.addingTimeInterval(3_600))
        #expect(restored.recovery?.isPending == true)
        #expect(restored.recovery?.pendingStart == recovered.snapshot.recovery?.pendingStart)
        #expect(restored.recovery?.pendingEnd == recovered.snapshot.recovery?.pendingEnd)
        #expect(TimeMath.summary(snapshot: restored, on: now, now: now).total == 20 * 60)
    }

    @Test("坏版本、重复 ID、非法引用和时间不变量阻止导入", arguments: [
        "version", "categoryID", "sessionID", "segmentID", "categoryReference", "segmentReference",
        "multipleActive", "pausedOpen", "endedWithoutDate", "zero", "reverse", "overlap", "future", "timeZone", "runningWithoutCheckpoint"
    ])
    func unsafeSnapshotsAreRejected(kind: String) throws {
        let now = testDate("2026-10-28T12:00:00Z")
        var value = validSnapshot(now: now)
        switch kind {
        case "version": value.schemaVersion += 1
        case "categoryID": value.categories.append(value.categories[0])
        case "sessionID": value.sessions.append(value.sessions[0])
        case "segmentID":
            var duplicate = value.sessions[0].segments[0]
            duplicate.startedAt = now.addingTimeInterval(-600)
            duplicate.endedAt = now.addingTimeInterval(-300)
            value.sessions[0].endedAt = now
            value.sessions[0].segments.append(duplicate)
        case "categoryReference": value.sessions[0].categoryID = UUID()
        case "segmentReference": value.sessions[0].segments[0].sessionID = UUID()
        case "multipleActive":
            value.sessions[0].status = .paused
            value.sessions[0].endedAt = nil
            var second = endedSession(start: now.addingTimeInterval(-600), end: now.addingTimeInterval(-300))
            second.status = .paused
            second.endedAt = nil
            value.sessions.append(second)
        case "pausedOpen":
            value.sessions[0].status = .paused
            value.sessions[0].endedAt = nil
            value.sessions[0].segments[0].endedAt = nil
        case "endedWithoutDate": value.sessions[0].endedAt = nil
        case "zero": value.sessions[0].segments[0].endedAt = value.sessions[0].segments[0].startedAt
        case "reverse": value.sessions[0].segments[0].endedAt = value.sessions[0].segments[0].startedAt.addingTimeInterval(-1)
        case "overlap": value.sessions.append(endedSession(start: now.addingTimeInterval(-3_000), end: now.addingTimeInterval(-1_200)))
        case "future":
            value.sessions[0].segments[0].endedAt = now.addingTimeInterval(60)
            value.sessions[0].endedAt = now.addingTimeInterval(60)
        case "timeZone": value.timeZoneIdentifier = "Unknown/NoCity"
        default:
            value.sessions[0].status = .running
            value.sessions[0].endedAt = nil
            value.sessions[0].segments[0].endedAt = nil
        }
        let data = try SnapshotCodec.encode(value)
        #expect(throws: FocusDeskError.self) { try SnapshotCodec.decode(data, now: now) }
    }

    @Test("损坏 JSON 和非法 UUID 被拒绝")
    func malformedFilesAreRejected() throws {
        let now = testDate("2026-10-28T12:00:00Z")
        #expect(throws: FocusDeskError.self) { try SnapshotCodec.decode(Data("{broken".utf8), now: now) }
        let snapshot = validSnapshot(now: now)
        let encoded = try SnapshotCodec.encode(snapshot)
        let text = try #require(String(data: encoded, encoding: .utf8))
        let invalid = text.replacingOccurrences(of: snapshot.sessions[0].id.uuidString, with: "not-a-uuid")
        #expect(throws: FocusDeskError.self) { try SnapshotCodec.decode(Data(invalid.utf8), now: now) }
    }

    @Test("恢复引用与待确认区间必须完整一致", arguments: ["missingEnd", "wrongOwner", "staleSegment", "reverse", "missingOwner", "endedOwner", "confirmedMismatch", "confirmedOverlap"])
    func malformedRecoveryMetadataIsRejected(kind: String) throws {
        let now = testDate("2026-10-28T12:00:00Z")
        var snapshot = validSnapshot(now: now)
        let confirmed = try #require(snapshot.sessions[0].segments[0].endedAt)
        snapshot.sessions[0].status = .paused
        snapshot.sessions[0].endedAt = nil
        snapshot.recovery = RecoveryRecord(
            sessionID: snapshot.sessions[0].id, segmentID: nil, lastConfirmedAt: confirmed,
            pendingStart: confirmed, pendingEnd: now
        )
        switch kind {
        case "missingEnd": snapshot.recovery?.pendingEnd = nil
        case "wrongOwner": snapshot.recovery?.sessionID = UUID()
        case "staleSegment": snapshot.recovery?.segmentID = snapshot.sessions[0].segments[0].id
        case "reverse": snapshot.recovery?.pendingStart = now.addingTimeInterval(1)
        case "missingOwner": snapshot.recovery?.sessionID = nil
        case "confirmedMismatch": snapshot.recovery?.lastConfirmedAt = confirmed.addingTimeInterval(-1)
        case "confirmedOverlap":
            snapshot.recovery?.pendingStart = confirmed.addingTimeInterval(-60)
            snapshot.recovery?.lastConfirmedAt = confirmed.addingTimeInterval(-60)
        default:
            snapshot.sessions[0].status = .ended
            snapshot.sessions[0].endedAt = confirmed
        }
        let data = try SnapshotCodec.encode(snapshot)
        #expect(throws: FocusDeskError.self) { try SnapshotCodec.decode(data, now: now) }
    }

    @Test("运行检查点不得超过导出时刻或校验时刻", arguments: ["afterExport", "future"])
    func runningCheckpointCannotClaimUnconfirmedFutureTime(kind: String) throws {
        let rig = try TestRig()
        try rig.controller.start(title: "校验检查点", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.checkpoint()
        var snapshot = rig.controller.snapshot
        let now = rig.clock.read().wall.addingTimeInterval(60)
        snapshot.recovery?.lastConfirmedAt = kind == "future"
            ? now.addingTimeInterval(60) : snapshot.exportedAt.addingTimeInterval(1)
        let data = try SnapshotCodec.encode(snapshot)
        #expect(throws: FocusDeskError.self) { try SnapshotCodec.decode(data, now: now) }
        #expect(throws: FocusDeskError.self) { try SnapshotCodec.frozen(snapshot, at: now) }
    }

    @Test("替换事务失败保留原记录，重试可完成替换")
    func replacementFailureDoesNotClearCurrentData() throws {
        let rig = try TestRig(now: testDate("2026-10-28T13:00:00Z"))
        try rig.controller.start(title: "原始记录", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.pause()
        let before = rig.controller.snapshot
        let incoming = validSnapshot(now: testDate("2026-10-28T12:00:00Z"))
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try rig.controller.replace(with: incoming) }
        #expect(rig.controller.snapshot == before)
        #expect(rig.store.snapshot == before)
        rig.store.failSaves = false
        try rig.controller.replace(with: incoming)
        #expect(rig.controller.snapshot.sessions == incoming.sessions)
        #expect(rig.controller.snapshot.categories == incoming.categories)
        #expect(rig.controller.snapshot.timeZoneIdentifier == incoming.timeZoneIdentifier)
        #expect(rig.controller.snapshot == rig.store.snapshot)
    }

    @Test("正在计时不能直接替换，坏版本不会破坏已有记录")
    func replacementRequiresPauseAndValidInput() throws {
        let rig = try TestRig(now: testDate("2026-10-28T13:00:00Z"))
        try rig.controller.start(title: "原始记录", categoryID: nil)
        rig.clock.advance(60)
        var incoming = validSnapshot(now: testDate("2026-10-28T12:00:00Z"))
        var before = rig.controller.snapshot
        #expect(throws: FocusDeskError.self) { try rig.controller.replace(with: incoming) }
        #expect(rig.controller.snapshot == before)
        try rig.controller.pause()
        before = rig.controller.snapshot
        incoming.schemaVersion = 999
        #expect(throws: FocusDeskError.self) { try rig.controller.replace(with: incoming) }
        #expect(rig.controller.snapshot == before)
        #expect(rig.store.snapshot == before)
    }
}
