/**
 * [INPUT]: 依赖 L10n、BackupArchive 的后台文件操作、DayBoundary 的统计日与 Observation。
 * [OUTPUT]: 提供 BackupService：提交后排队的每日备份、等待空闲，以及保护、导出、读取的异步入口；发布 lastSuccess、lastError。
 * [POS]: Persistence 的主线程门面。主线程只交出快照并接收结果；编码、写盘、校验与轮换都在 BackupArchive 中执行。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation
import OSLog

@Observable
@MainActor
final class BackupService: SnapshotBackup {
    private(set) var lastSuccess: Date?
    private(set) var lastError: String?
    /// 实际写盘的每日备份次数；验收用它核对排队合并。
    @ObservationIgnored private(set) var writeCount = 0

    private static let logger = Logger(subsystem: AppIdentity.subsystem, category: "Backup")
    @ObservationIgnored private let archive: BackupArchive
    /// 待写入的每日快照。同一统计日只留最新一份；跨日界的快照各自保留，前一天的最终状态不丢。
    @ObservationIgnored private var pending: [PendingDaily] = []
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var drain: Task<Void, Never>?

    init(directory: URL? = nil) throws {
        do {
            let directory = try directory ?? AppPaths.backupDirectory()
            try AppPaths.createDirectory(directory)
            archive = BackupArchive(directory: directory)
        } catch {
            throw Self.logged(error, operation: L10n.text("无法打开本地备份目录", "Couldn’t open the local backup folder"))
        }
        // 启动扫描在后台解码最新文件，打开应用不等待备份目录。
        scan = Task { [weak self, archive] in
            let found = await archive.latestSuccess(now: Date())
            self?.recordSuccess(found)
            self?.scan = nil
        }
    }

    /// 后台仍有扫描、排队或写入时为真。
    var isBusy: Bool { scan != nil || drain != nil }

    // MARK: - 后台每日备份

    /// 交出已提交的快照后立即返回；写入、校验与轮换在后台串行执行。
    func schedule(_ snapshot: WorkspaceSnapshot, at date: Date) {
        let entry = PendingDaily(day: DayBoundary(snapshot).day(containing: date), snapshot: snapshot, now: date)
        if let last = pending.last, last.day == entry.day { pending[pending.count - 1] = entry }
        else { pending.append(entry) }
        guard drain == nil else { return }
        drain = Task { [weak self] in await self?.drainPending() }
    }

    private func drainPending() async {
        while !pending.isEmpty {
            let next = pending.removeFirst()
            do {
                let result = try await archive.backup(next.snapshot, now: next.now, force: false)
                applyDaily(result)
            } catch {
                lastError = Self.logged(error, operation: L10n.text("无法写入每日备份", "Couldn’t save the daily backup")).localizedDescription
            }
        }
        drain = nil
    }

    /// 等待扫描和排队写入全部完成，结果已交回主线程。
    func idle() async {
        while let current = scan ?? drain { await current.value }
    }

    // MARK: - 用户操作与验收入口

    /// 排在已排队的写入之后直接写入当日文件；验收与基准使用。
    @discardableResult
    func backup(_ snapshot: WorkspaceSnapshot, now: Date, force: Bool = false) async throws -> URL {
        await idle()
        let result = try await capture(L10n.text("无法读写备份文件", "Couldn’t access the backup file")) { try await archive.backup(snapshot, now: now, force: force) }
        applyDaily(result)
        return result.url
    }

    /// 导入前的保护快照：返回前已写入并校验，确认页只在它成功后出现。
    @discardableResult
    func protect(_ snapshot: WorkspaceSnapshot, now: Date) async throws -> URL {
        let url = try await capture(L10n.text("无法读写备份文件", "Couldn’t access the backup file")) { try await archive.protect(snapshot, now: now) }
        recordSuccess(now)
        return url
    }

    func export(_ snapshot: WorkspaceSnapshot, to url: URL, now: Date) async throws {
        try await capture(L10n.text("无法读写备份文件", "Couldn’t access the backup file")) { try await archive.export(snapshot, to: url, now: now) }
    }

    func read(from url: URL, now: Date) async throws -> WorkspaceSnapshot {
        try await capture(L10n.text("无法读写备份文件", "Couldn’t access the backup file")) { try await archive.read(from: url, now: now) }
    }

    // MARK: - 结果交回主线程

    private func applyDaily(_ result: DailyBackup) {
        if result.wrote { writeCount += 1 }
        recordSuccess(result.success)
        lastError = nil
    }

    private func recordSuccess(_ date: Date?) {
        guard let date else { return }
        lastSuccess = max(lastSuccess ?? date, date)
    }

    private func capture<Value: Sendable>(_ operation: String, _ work: () async throws -> Value) async throws -> Value {
        do {
            let value = try await work()
            lastError = nil
            return value
        } catch {
            let wrapped = Self.logged(error, operation: operation)
            lastError = wrapped.localizedDescription
            throw wrapped
        }
    }

    /// 日志只写错误域和代码，不写事项和备注。
    private static func logged(_ error: Error, operation: String) -> FocusDeskError {
        let detail = error as NSError
        logger.error("备份操作失败，错误域：\(detail.domain, privacy: .public)，代码：\(detail.code, privacy: .public)")
        return BackupArchive.failure(error, operation: operation)
    }
}

private struct PendingDaily {
    let day: CalendarDay
    let snapshot: WorkspaceSnapshot
    let now: Date
}
