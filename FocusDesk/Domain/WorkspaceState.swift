/**
 * [INPUT]: 依赖 L10n、SessionStore、SnapshotValidator、DayFocusTotals 和备份协议。
 * [OUTPUT]: 提供共享当日汇总、可观察快照、计时检查点、语言变化回调、替换标识和操作错误。
 * [POS]: 计时与计划共享保存边界；提交成功才发布状态，再把快照交给后台备份。检查点提交不刷新备份。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation
import OSLog

/// 提交用途由调用方声明。检查点保存计时与提醒的恢复事实，不刷新备份。
enum CommitKind: Sendable {
    case change
    case checkpoint
    case replacement
}

@Observable @MainActor
final class WorkspaceState {
    private(set) var snapshot: WorkspaceSnapshot
    /// 仅成功替换工作区后改变，通知派生服务丢弃旧工作区的运行状态。
    private(set) var replacementID = UUID()
    var errorMessage: String?
    @ObservationIgnored var onLanguageChange: ((AppLanguage?) -> Void)?
    var backupService: (any SnapshotBackup)?
    @ObservationIgnored private let store: any SessionStore
    @ObservationIgnored private let logger = Logger(subsystem: AppIdentity.subsystem, category: "Workspace")

    @ObservationIgnored private var dayTotals: DayFocusTotals?

    func focusTotals(at now: Date) -> DayFocusTotals {
        let value = snapshot
        if let dayTotals, now >= dayTotals.interval.start, now < dayTotals.interval.end { return dayTotals }
        let fresh = DayFocusTotals(snapshot: value, now: now)
        dayTotals = fresh
        return fresh
    }

    init(store: any SessionStore) throws {
        self.store = store
        snapshot = try store.load()
    }

    func advanceTimer(to date: Date, runID: UUID) throws {
        guard let previous = snapshot.recovery, previous.runID == runID else {
            throw FocusDeskError.invalid(L10n.text("当前计时身份已变化。", "The active timer has changed."))
        }
        let checkpoint = try TimerCheckpoint(previous: previous, date: date)
        let next = try checkpoint.advancing(snapshot)
        if let timer = store as? TimerCheckpointStore {
            try timer.advance(checkpoint)
            snapshot = next
        } else {
            try commit(next, at: date, kind: .checkpoint)
        }
    }

    func commit(_ candidate: WorkspaceSnapshot, at date: Date, kind: CommitKind = .change) throws {
        var next = candidate
        next.exportedAt = date
        let evidence = max(SnapshotValidator.evidenceDate(snapshot, now: date), snapshot.recovery?.lastConfirmedAt ?? date)
        try SnapshotValidator.validate(next, now: evidence)
        do { try store.save(next, replacing: snapshot) }
        catch let error as FocusDeskError { throw error }
        catch { throw FocusDeskError.persistence(error.localizedDescription) }
        if snapshot.sessions != next.sessions || snapshot.dailyGoal?.categoryIDs != next.dailyGoal?.categoryIDs
            || snapshot.dayStartHour != next.dayStartHour || snapshot.timeZoneIdentifier != next.timeZoneIdentifier {
            dayTotals = nil
        }
        let previousLanguage = snapshot.reminderPreferences.language
        snapshot = next
        if next.reminderPreferences.language != previousLanguage {
            onLanguageChange?(next.reminderPreferences.language)
        }
        if kind == .replacement { replacementID = UUID() }
        guard kind != .checkpoint else { return }
        backupService?.schedule(next, at: date)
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
            report(error)
            return false
        }
    }

    /// 含后台文件操作的用户动作：错误呈现与同步版本一致。
    @discardableResult
    func performAsync(_ action: () async throws -> Void) async -> Bool {
        do {
            try await action()
            errorMessage = nil
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func report(_ error: Error) {
        logger.error("用户操作未完成：\(String(describing: type(of: error)), privacy: .public)")
        errorMessage = error.localizedDescription
    }
}
