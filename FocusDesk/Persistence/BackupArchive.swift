/**
 * [INPUT]: 依赖 L10n、SnapshotCodec 的冻结与编解码、DayBoundary 的统计日、BackupRetention 与本地文件系统。
 * [OUTPUT]: 提供 actor BackupArchive：每日备份、保护快照、导出、读取与启动扫描的文件操作，以及统一的错误转换；DailyBackup 结果。
 * [POS]: Persistence 的备份文件执行者。actor 串行执行，所有编码、写盘、校验与轮换都离开主线程；不持有界面状态。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

/// 备份目录的唯一执行者。方法内部没有挂起点，因此每次操作在 actor 上完整串行执行。
actor BackupArchive {
    let directory: URL
    private let fileManager = FileManager.default
    private var written: WrittenBackup?
    /// 本进程已校验的每日文件；尺寸和修改时刻未变时轮换不再解码。
    private var verifiedStamps: [String: FileStamp] = [:]

    /// 调用方负责先创建目录。
    init(directory: URL) {
        self.directory = directory
    }

    // MARK: - 启动扫描

    /// 两类文件各自从新到旧解码，取首个有效快照的导出时刻；耗时不随历史增长。
    /// 顺带清理上次进程中断时遗留的临时文件。
    func latestSuccess(now: Date) -> Date? {
        removeStaleTemporaryFiles(now: now)
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { return nil }
        var latest: Date?
        for group in [files.filter { Self.dailyDay($0) != nil }, files.filter(Self.isProtection)] {
            for file in group.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                guard let snapshot = try? verifiedSnapshot(at: file, now: now) else { continue }
                latest = max(latest ?? snapshot.exportedAt, snapshot.exportedAt)
                if Self.dailyDay(file) != nil { verifiedStamps[file.lastPathComponent] = FileStamp(file) }
                break
            }
        }
        return latest
    }

    // MARK: - 每日备份、保护、导出与读取

    /// 写入当日文件；与进程内记录等价时跳过。返回文件位置、成功时刻与是否实际写盘。
    func backup(_ snapshot: WorkspaceSnapshot, now: Date, force: Bool) throws -> DailyBackup {
        let frozen = try SnapshotCodec.frozen(snapshot, at: now)
        let target = directory.appendingPathComponent(try dailyName(frozen, at: now))
        if !force, let previous = previousBackup(at: target, now: now), equivalent(previous, frozen) {
            return DailyBackup(url: target, success: previous.exportedAt, wrote: false)
        }
        let createsDate = !fileManager.fileExists(atPath: target.path)
        try writeVerified(frozen, to: target, now: now)
        remember(frozen, at: target)
        // 成功快照已经存在，删除失败只会多留文件。轮换每个日期只执行一次。
        if createsDate { try pruneDailyBackups(now: now) }
        return DailyBackup(url: target, success: now, wrote: true)
    }

    func protect(_ snapshot: WorkspaceSnapshot, now: Date) throws -> URL {
        let frozen = try SnapshotCodec.frozen(snapshot, at: now)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let timestamp = formatter.string(from: now).replacingOccurrences(of: ":", with: "")
        let target = directory.appendingPathComponent("protection-\(timestamp)-\(UUID().uuidString).json")
        try writeVerified(frozen, to: target, now: now)
        return target
    }

    func export(_ snapshot: WorkspaceSnapshot, to url: URL, now: Date) throws {
        try withSelectedFile(url) {
            let frozen = try SnapshotCodec.frozen(snapshot, at: now)
            try writeVerified(frozen, to: url, now: now)
        }
    }

    func read(from url: URL, now: Date) throws -> WorkspaceSnapshot {
        try withSelectedFile(url) { try verifiedSnapshot(at: url, now: now) }
    }

    // MARK: - 先验证，再替换

    private func writeVerified(_ snapshot: WorkspaceSnapshot, to target: URL, now: Date) throws {
        guard target.isFileURL else { throw FocusDeskError.invalid(L10n.text("备份位置必须是本地文件。", "Backups must be saved locally.")) }
        let data = try SnapshotCodec.encode(snapshot)
        let temporary = target.deletingLastPathComponent()
            .appendingPathComponent("\(Self.temporaryPrefix)\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporary) }

        try data.write(to: temporary, options: .withoutOverwriting)
        let written = try Data(contentsOf: temporary, options: .mappedIfSafe)
        guard written == data else { throw FocusDeskError.persistence(L10n.text("备份写入校验失败，旧快照已保留。", "Backup verification failed. The previous snapshot is intact.")) }
        _ = try SnapshotCodec.decode(written, now: now)

        if fileManager.fileExists(atPath: target.path) {
            let values = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw FocusDeskError.persistence(L10n.text("备份目标不是常规文件，旧快照已保留。", "The destination isn’t a regular file. The previous snapshot is intact."))
            }
            _ = try fileManager.replaceItemAt(target, withItemAt: temporary)
        } else {
            try fileManager.moveItem(at: temporary, to: target)
        }

        let committed = try Data(contentsOf: target, options: .mappedIfSafe)
        guard committed == data else { throw FocusDeskError.persistence(L10n.text("备份替换校验失败，旧日期快照已保留。", "Couldn’t verify the replacement. The older snapshot is intact.")) }
        _ = try SnapshotCodec.decode(committed, now: now)
    }

    private func verifiedSnapshot(at url: URL, now: Date) throws -> WorkspaceSnapshot {
        guard url.isFileURL else { throw FocusDeskError.invalid(L10n.text("请选择本地备份文件。", "Choose a local backup file.")) }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw FocusDeskError.invalid(L10n.text("请选择 JSON 备份文件。", "Choose a JSON backup file."))
        }
        return try SnapshotCodec.decode(Data(contentsOf: url, options: .mappedIfSafe), now: now)
    }

    private func equivalent(_ first: WorkspaceSnapshot, _ second: WorkspaceSnapshot) -> Bool {
        var normalized = first
        normalized.exportedAt = second.exportedAt
        return normalized == second
    }

    /// 写入中途退出会留下隐藏临时文件。超过一小时仍在的，视为遗留并删除。
    private func removeStaleTemporaryFiles(now: Date) {
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: []
        ) else { return }
        for file in files where file.lastPathComponent.hasPrefix(Self.temporaryPrefix) {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, now.timeIntervalSince(modified) > 3_600 { try? fileManager.removeItem(at: file) }
        }
    }

    private static let temporaryPrefix = ".focusdesk-"

    // MARK: - 进程内记录

    /// 上一次写入或核对过的当日文件。文件尺寸和修改时刻未变时，免去读盘解码。
    private struct WrittenBackup {
        let target: URL
        let snapshot: WorkspaceSnapshot
        let stamp: FileStamp
    }

    private struct FileStamp: Equatable {
        let size: Int?
        let modified: Date?

        init?(_ target: URL) {
            var url = target
            // URL 会缓存资源值；替换文件后必须重新读取。
            url.removeAllCachedResourceValues()
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            size = values.fileSize
            modified = values.contentModificationDate
        }
    }

    private func previousBackup(at target: URL, now: Date) -> WorkspaceSnapshot? {
        if let written, written.target == target {
            // 外部改动或删除过文件时不信任记录，直接重写。
            return FileStamp(target) == written.stamp ? written.snapshot : nil
        }
        // 进程内首次遇到该日期：读盘一次，之后只用记录比较。
        guard let previous = try? verifiedSnapshot(at: target, now: now) else { return nil }
        remember(previous, at: target)
        return previous
    }

    private func remember(_ snapshot: WorkspaceSnapshot, at target: URL) {
        let stamp = FileStamp(target)
        written = stamp.map { WrittenBackup(target: target, snapshot: snapshot, stamp: $0) }
        verifiedStamps[target.lastPathComponent] = stamp
    }

    // MARK: - 按统计日保留日期

    private func dailyName(_ snapshot: WorkspaceSnapshot, at now: Date) throws -> String {
        guard TimeZone(identifier: snapshot.timeZoneIdentifier) != nil else {
            throw FocusDeskError.invalid(L10n.text("统计时区无效。", "Invalid time zone."))
        }
        let day = DayBoundary(snapshot).day(containing: now)
        guard day.isValid else { throw FocusDeskError.invalid(L10n.text("备份日期超出支持范围。", "The backup date is out of range.")) }
        return "focusdesk-\(day.storageValue).json"
    }

    private func pruneDailyBackups(now: Date) throws {
        let candidates = try fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        // 损坏文件保留为故障证据：不占保留名额，也不被删除。
        var verified: [CalendarDay: URL] = [:]
        for candidate in candidates {
            guard let day = Self.dailyDay(candidate), isVerified(candidate, now: now) else { continue }
            verified[day] = candidate
        }
        let kept = BackupRetention.keptDays(verified.keys)
        for (day, old) in verified where !kept.contains(day) {
            do { try fileManager.removeItem(at: old) }
            catch { throw Self.failure(error, operation: L10n.text("备份已保存，但旧日期快照无法删除", "Backup saved, but older snapshots couldn’t be removed")) }
            verifiedStamps[old.lastPathComponent] = nil
        }
    }

    /// 启动后的首次轮换完整校验；之后只解码新增或被改动的文件。
    private func isVerified(_ url: URL, now: Date) -> Bool {
        let stamp = FileStamp(url)
        if let stamp, verifiedStamps[url.lastPathComponent] == stamp { return true }
        guard (try? verifiedSnapshot(at: url, now: now)) != nil else { return false }
        verifiedStamps[url.lastPathComponent] = stamp
        return true
    }

    private static func dailyDay(_ url: URL) -> CalendarDay? {
        let name = url.lastPathComponent
        guard name.range(of: #"^focusdesk-[0-9]{4}-[0-9]{2}-[0-9]{2}\.json$"#, options: .regularExpression) != nil else {
            return nil
        }
        return try? CalendarDay(storageValue: String(name.dropFirst("focusdesk-".count).dropLast(".json".count)))
    }

    private static func isProtection(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix("protection-") && url.pathExtension == "json"
    }

    // MARK: - 用户文件授权与错误转换

    private func withSelectedFile<Value>(_ url: URL, operation: () throws -> Value) throws -> Value {
        guard url.isFileURL else { throw FocusDeskError.invalid(L10n.text("请选择本地文件。", "Choose a local file.")) }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try operation()
    }

    /// 已知错误原样返回；文件系统错误转为带操作说明和错误代码的统一错误。
    nonisolated static func failure(_ error: Error, operation: String) -> FocusDeskError {
        if let known = error as? FocusDeskError { return known }
        return .persistence(L10n.text("\(operation)。请检查文件权限与磁盘空间。错误代码：\((error as NSError).code)。", "\(operation). Check file permissions and free disk space. Error \((error as NSError).code)."))
    }
}

/// 一次每日备份的结果：未写盘表示与上一份等价。
struct DailyBackup: Sendable {
    let url: URL
    let success: Date
    let wrote: Bool
}
