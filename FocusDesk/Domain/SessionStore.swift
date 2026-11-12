/**
 * [INPUT]: 依赖 Domain 的一致性值类型快照。
 * [OUTPUT]: 提供存储、备份能力边界与统一错误类型。
 * [POS]: 控制器依赖此协议；SQLite 实现在 Persistence。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

@MainActor
protocol SessionStore: AnyObject {
    func load() throws -> WorkspaceSnapshot
    func save(_ snapshot: WorkspaceSnapshot) throws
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

    var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        case .persistence(let message): "保存失败：\(message)"
        case .recoveryRequired: "请先核对待确认时间。"
        case .noActiveSession: "当前没有可操作的记录。"
        case .alreadyActive: "已有未结束记录，请先结束或换事项。"
        }
    }
}
