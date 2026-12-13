/**
 * [INPUT]: 依赖 Domain 的一致性值类型快照。
 * [OUTPUT]: 提供快照存储、计时检查点、备份能力与统一错误类型。
 * [POS]: 控制器依赖此协议；SQLite 实现在 Persistence。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

@MainActor
protocol SessionStore: AnyObject {
    func load() throws -> WorkspaceSnapshot
    func save(_ snapshot: WorkspaceSnapshot) throws
    func save(_ snapshot: WorkspaceSnapshot, replacing expected: WorkspaceSnapshot) throws
}

extension SessionStore {
    func save(_ snapshot: WorkspaceSnapshot, replacing expected: WorkspaceSnapshot) throws {
        try save(snapshot)
    }
}

/// 仅允许推进同一次计时的确认时刻。其他字段由存储从已提交基线取得。
struct TimerCheckpoint {
    let previous: RecoveryRecord
    let date: Date

    init(previous: RecoveryRecord, date: Date) throws {
        guard previous.segmentID != nil, previous.sessionID != nil,
              !previous.isPending, !previous.cleanExit, date.timeIntervalSinceReferenceDate.isFinite,
              date >= previous.lastConfirmedAt else {
            throw FocusDeskError.invalid("计时检查点无效，已保留上次确认的时间。")
        }
        self.previous = previous
        self.date = date
    }

    func advancing(_ snapshot: WorkspaceSnapshot) throws -> WorkspaceSnapshot {
        guard snapshot.recovery == previous else { throw FocusDeskError.workspaceChanged }
        var result = snapshot
        result.exportedAt = date
        result.recovery?.lastConfirmedAt = date
        return result
    }
}

@MainActor
protocol TimerCheckpointStore: SessionStore {
    func advance(_ checkpoint: TimerCheckpoint) throws
}

@MainActor
protocol SnapshotBackup: AnyObject {
    /// 交出已提交的快照后立即返回；实现方在主线程之外写入，失败不影响业务保存。
    func schedule(_ snapshot: WorkspaceSnapshot, at date: Date)
}

enum FocusDeskError: LocalizedError, Equatable {
    case invalid(String)
    case persistence(String)
    case recoveryRequired
    case noActiveSession
    case alreadyActive
    case workspaceChanged

    var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        case .persistence(let message): "保存失败：\(message)"
        case .recoveryRequired: "请先核对待确认时间。"
        case .noActiveSession: "当前没有可操作的记录。"
        case .alreadyActive: "已有未结束记录，请先结束或换事项。"
        case .workspaceChanged: "数据已在其他窗口或进程中更改。已停止写入，请保留草稿并重新打开应用。"
        }
    }
}
