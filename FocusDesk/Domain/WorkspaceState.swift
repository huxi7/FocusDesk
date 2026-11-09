/**
 * [INPUT]: 依赖 SessionStore、SnapshotValidator 和备份协议。
 * [OUTPUT]: 提供唯一可观察快照、事务提交、提交用途和操作错误。
 * [POS]: 计时与计划共享保存边界；提交成功才发布状态，检查点提交不刷新备份。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation
import OSLog

/// 提交用途由调用方声明。检查点只为意外退出保存确认时刻，不刷新备份。
enum CommitKind: Sendable {
    case change
    case checkpoint
}

@Observable @MainActor
final class WorkspaceState {
    private(set) var snapshot: WorkspaceSnapshot
    var errorMessage: String?
    var backupService: (any SnapshotBackup)?
    @ObservationIgnored private let store: any SessionStore
    @ObservationIgnored private let logger = Logger(subsystem: "local.focusdesk.app", category: "Workspace")

    init(store: any SessionStore) throws {
        self.store = store
        snapshot = try store.load()
    }

    func commit(_ candidate: WorkspaceSnapshot, at date: Date, kind: CommitKind = .change) throws {
        var next = candidate
        next.exportedAt = date
        let evidence = max(SnapshotValidator.evidenceDate(snapshot, now: date), snapshot.recovery?.lastConfirmedAt ?? date)
        try SnapshotValidator.validate(next, now: evidence)
        do { try store.save(next) }
        catch let error as FocusDeskError { throw error }
        catch { throw FocusDeskError.persistence(error.localizedDescription) }
        snapshot = next
        guard kind == .change, let backupService else { return }
        do { _ = try backupService.backup(next, now: date, force: false) }
        catch { logger.error("本机备份失败，业务保存已完成。") }
    }

    func update(at date: Date, _ change: (inout WorkspaceSnapshot) throws -> Void) throws {
        var next = snapshot
        try change(&next)
        try commit(next, at: date)
    }

    @discardableResult
    func perform(_ action: () throws -> Void) -> Bool {
        do {
            try action()
            errorMessage = nil
            return true
        } catch {
            logger.error("用户操作未完成：\(String(describing: type(of: error)), privacy: .public)")
            errorMessage = error.localizedDescription
            return false
        }
    }
}
