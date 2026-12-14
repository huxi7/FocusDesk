/**
 * [INPUT]: 依赖 L10n、JSON 编解码、快照不变量和导出时刻。
 * [OUTPUT]: 提供带版本快照及运行状态的只读冻结副本。
 * [POS]: 备份边界；真实计时不会因导出而结束。只有冻结运行记录时才重验结果。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum SnapshotCodec {
    static func encode(_ snapshot: WorkspaceSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(snapshot)
    }

    static func decode(_ data: Data, now: Date) throws -> WorkspaceSnapshot {
        guard data.count <= 100_000_000 else { throw FocusDeskError.invalid(L10n.text("备份文件超过 100 MB。", "The backup exceeds 100 MB.")) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let snapshot: WorkspaceSnapshot
        do { snapshot = try decoder.decode(WorkspaceSnapshot.self, from: data) }
        catch { throw FocusDeskError.invalid(L10n.text("无法读取备份：文件损坏或格式不正确。", "The backup is damaged or in the wrong format.")) }
        try SnapshotValidator.validate(snapshot, now: now)
        guard snapshot.exportedAt <= now.addingTimeInterval(TimingPolicy.serializationTolerance) else {
            throw FocusDeskError.invalid(L10n.text("备份时间位于未来，请核对系统时间。", "This backup is dated in the future. Check the system clock."))
        }
        return try frozen(snapshot, at: snapshot.exportedAt)
    }

    static func frozen(_ snapshot: WorkspaceSnapshot, at date: Date) throws -> WorkspaceSnapshot {
        let evidence = SnapshotValidator.evidenceDate(snapshot, now: date)
        try SnapshotValidator.validate(snapshot, now: evidence)
        var result = snapshot
        result.exportedAt = date
        guard let index = result.sessions.firstIndex(where: { $0.status == .running }) else {
            // 无运行记录时只改导出时刻；校验只读取该时刻是否有限，不必整份重验。
            guard date.timeIntervalSince1970.isFinite else { throw FocusDeskError.invalid(L10n.text("备份日期无效。", "Invalid backup date.")) }
            return result
        }
        guard let segmentIndex = result.sessions[index].segments.firstIndex(where: { $0.endedAt == nil }) else {
            throw FocusDeskError.invalid(L10n.text("运行记录缺少片段。", "A running session is missing a focus interval."))
        }
        let start = result.sessions[index].segments[segmentIndex].startedAt
        guard date >= start else { throw FocusDeskError.invalid(L10n.text("快照时间早于片段开始。", "The snapshot predates the start of a focus interval.")) }
        if date == start { result.sessions[index].segments.remove(at: segmentIndex) }
        else { result.sessions[index].segments[segmentIndex].endedAt = date }
        result.sessions[index].status = .paused
        result.sessions[index].updatedAt = date
        result.recovery = RecoveryRecord(sessionID: result.sessions[index].id, segmentID: nil, lastConfirmedAt: date, cleanExit: true)
        try SnapshotValidator.validate(result, now: evidence)
        return result
    }
}
