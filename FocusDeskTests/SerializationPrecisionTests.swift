/**
 * [INPUT]: 依赖 Date 纪元转换、快照编解码与真实备份文件。
 * [OUTPUT]: 验证片段与到达的小数时间往返，以及未来时间的拒绝边界。
 * [POS]: 数值精度回归；序列化舍入不得阻止刚生成的备份。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("序列化时间精度", .serialized)
@MainActor
struct SerializationPrecisionTests {
    @Test("V4 到达在 SQLite 中精确重开，JSON 容忍纪元舍入", arguments: [1, 17, 127])
    func arrivalPrecision(index: Int) throws {
        let now = fractionalDate(index)
        var snapshot = endedSnapshot(at: now)
        snapshot.arrivals = [ArrivalRecord(day: DayBoundary(snapshot).day(containing: now), arrivedAt: now)]
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        try SQLiteSessionStore(url: url).save(snapshot)
        #expect(try SQLiteSessionStore(url: url).load() == snapshot)
        let decoded = try SnapshotCodec.decode(SnapshotCodec.encode(snapshot), now: now)
        #expect(abs(try #require(decoded.arrivals.first).arrivedAt.timeIntervalSince(now)) < 0.001)
        snapshot.arrivals[0].arrivedAt = now.addingTimeInterval(1)
        #expect(throws: FocusDeskError.self) { _ = try SnapshotCodec.decode(SnapshotCodec.encode(snapshot), now: now) }
    }

    @Test("128 个小数时间点在同一 now 下可恢复结束及运行副本", arguments: 1...128)
    func fractionalDatesRoundTripAtTheOriginalInstant(index: Int) throws {
        let now = fractionalDate(index)
        for snapshot in [endedSnapshot(at: now), runningSnapshot(at: now)] {
            let data = try SnapshotCodec.encode(snapshot)
            let restored = try SnapshotCodec.decode(data, now: now)
            let session = try #require(restored.sessions.first)
            let end = try #require(session.segments.first?.endedAt)
            let duration = TimeMath.duration(of: session, at: now)
            #expect(abs(restored.exportedAt.timeIntervalSince(now)) < 0.001)
            #expect(abs(end.timeIntervalSince(now)) < 0.001)
            #expect(abs(duration - 60.0) < 0.001)
            #expect(session.id == snapshot.sessions[0].id)
            #expect(session.status != .running)
        }
    }

    @Test("128 个小数时间点的实际备份可立即从文件恢复", arguments: 1...128)
    func fractionalBackupFilesCanBeReadImmediately(index: Int) async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let now = fractionalDate(index)
        let snapshot = runningSnapshot(at: now)
        let url = try await service.backup(snapshot, now: now, force: true)
        #expect(FileManager.default.fileExists(atPath: url.path))
        let restored = try await service.read(from: url, now: now)
        let session = try #require(restored.sessions.first)
        let duration = TimeMath.duration(of: session, at: now)
        #expect(abs(restored.exportedAt.timeIntervalSince(now)) < 0.001)
        #expect(abs(duration - 60.0) < 0.001)
        #expect(session.status == .paused)
        #expect(service.lastSuccess == now)
        #expect(service.lastError == nil)
    }

    @Test("导出、片段和检查点超过 now 至少一秒仍被拒绝", arguments: ["export", "segmentEnd", "segmentStart", "checkpoint"])
    func serializationToleranceDoesNotAdmitFutureWork(field: String) throws {
        let now = fractionalDate(17)
        for offset in [1.0, 60.0] {
            var snapshot = field == "checkpoint" ? runningSnapshot(at: now) : endedSnapshot(at: now)
            let future = now.addingTimeInterval(offset)
            switch field {
            case "export": snapshot.exportedAt = future
            case "segmentEnd":
                snapshot.sessions[0].segments[0].endedAt = future
                snapshot.sessions[0].endedAt = future
            case "segmentStart":
                snapshot.sessions[0].segments[0].startedAt = future
                snapshot.sessions[0].segments[0].endedAt = future.addingTimeInterval(60)
                snapshot.sessions[0].endedAt = future.addingTimeInterval(60)
            default: snapshot.recovery?.lastConfirmedAt = future
            }
            let data = try SnapshotCodec.encode(snapshot)
            #expect(throws: FocusDeskError.self) { try SnapshotCodec.decode(data, now: now) }
        }
    }

    @Test("未来一秒的片段不能覆盖同日成功备份")
    func futureSegmentDoesNotReplaceFractionalBackup() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let now = fractionalDate(17)
        var snapshot = endedSnapshot(at: now)
        let url = try await service.backup(snapshot, now: now, force: true)
        let original = try Data(contentsOf: url)
        snapshot.sessions[0].segments[0].endedAt = now.addingTimeInterval(1)
        snapshot.sessions[0].endedAt = now.addingTimeInterval(1)
        await #expect(throws: FocusDeskError.self) { try await service.backup(snapshot, now: now, force: true) }
        #expect(try Data(contentsOf: url) == original)
        #expect(service.lastSuccess == now)
        #expect(service.lastError?.isEmpty == false)
        let restored = try await service.read(from: url, now: now)
        let duration = TimeMath.duration(of: try #require(restored.sessions.first), at: now)
        #expect(abs(duration - 60.0) < 0.001)
    }

    // MARK: - 参考纪元中的小数样本

    private func fractionalDate(_ index: Int) -> Date {
        // 在 Date 的参考纪元上加小数，覆盖 Unix 毫秒转换舍入。
        testDate("2026-10-01T12:00:00Z").addingTimeInterval(Double(index) / 997.0)
    }

    private func endedSnapshot(at now: Date) -> WorkspaceSnapshot {
        WorkspaceSnapshot(
            exportedAt: now, timeZoneIdentifier: "UTC",
            sessions: [endedSession(start: now.addingTimeInterval(-60), end: now)]
        )
    }

    private func runningSnapshot(at now: Date) -> WorkspaceSnapshot {
        var snapshot = endedSnapshot(at: now)
        snapshot.sessions[0].status = .running
        snapshot.sessions[0].endedAt = nil
        snapshot.sessions[0].segments[0].endedAt = nil
        snapshot.recovery = RecoveryRecord(
            sessionID: snapshot.sessions[0].id,
            segmentID: snapshot.sessions[0].segments[0].id,
            lastConfirmedAt: now
        )
        return snapshot
    }
}
