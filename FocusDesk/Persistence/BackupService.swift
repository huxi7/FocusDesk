/**
 * [INPUT]: 依赖业务快照编解码、本地文件原子替换、DayBoundary 的统计日与 BackupRetention。
 * [OUTPUT]: 提供每日备份、恢复保护、用户导出和导入验证。
 * [POS]: Persistence 的文件边界；热路径只比较进程内记录，新建当日文件后才按分级规则淘汰旧日期。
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

    private static let logger = Logger(subsystem: "FocusDesk", category: "Backup")
    private let directory: URL
    private let fileManager = FileManager.default
    @ObservationIgnored private var written: WrittenBackup?
    /// 本进程已校验的每日文件；尺寸和修改时刻未变时轮换不再解码。
    @ObservationIgnored private var verifiedStamps: [String: FileStamp] = [:]

    init(directory: URL? = nil) throws {
        do {
            self.directory = try directory ?? AppPaths.backupDirectory()
            try AppPaths.createDirectory(self.directory)
            let files = try fileManager.contentsOfDirectory(
                at: self.directory, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            let now = Date()
            // 文件名自带日期或时刻：两类各自从新到旧解码，取首个有效快照，启动耗时不随历史增长。
            for group in [files.filter { Self.dailyDay($0) != nil }, files.filter(Self.isProtection)] {
                for file in group.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                    guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                          let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                          let snapshot = try? SnapshotCodec.decode(data, now: now) else { continue }
                    lastSuccess = max(lastSuccess ?? snapshot.exportedAt, snapshot.exportedAt)
                    if Self.dailyDay(file) != nil { verifiedStamps[file.lastPathComponent] = FileStamp(file) }
                    break
                }
            }
        } catch {
            throw Self.fileError(error, operation: "无法打开本地备份目录")
        }
    }

    @discardableResult
    func backup(_ snapshot: WorkspaceSnapshot, now: Date, force: Bool = false) throws -> URL {
        try captureError {
            let frozen = try SnapshotCodec.frozen(snapshot, at: now)
            let target = directory.appendingPathComponent(try dailyName(frozen, at: now))
            if !force, let previous = previousBackup(at: target, now: now), equivalent(previous, frozen) {
                lastSuccess = max(lastSuccess ?? previous.exportedAt, previous.exportedAt)
                return target
            }
            let createsDate = !fileManager.fileExists(atPath: target.path)
            try writeVerified(frozen, to: target, now: now)
            remember(frozen, at: target)
            lastSuccess = now
            // 成功快照已经存在，删除失败只会多留文件。轮换每个日期只执行一次。
            if createsDate { try pruneDailyBackups(now: now) }
            return target
        }
    }

    @discardableResult
    func protect(_ snapshot: WorkspaceSnapshot, now: Date) throws -> URL {
        try captureError {
            let frozen = try SnapshotCodec.frozen(snapshot, at: now)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            let timestamp = formatter.string(from: now).replacingOccurrences(of: ":", with: "")
            let target = directory.appendingPathComponent("protection-\(timestamp)-\(UUID().uuidString).json")
            try writeVerified(frozen, to: target, now: now)
            lastSuccess = now
            return target
        }
    }

    func export(_ snapshot: WorkspaceSnapshot, to url: URL, now: Date) throws {
        try captureError {
            try withSelectedFile(url) {
                let frozen = try SnapshotCodec.frozen(snapshot, at: now)
                try writeVerified(frozen, to: url, now: now)
            }
        }
    }

    func read(from url: URL, now: Date) throws -> WorkspaceSnapshot {
        try captureError {
            try withSelectedFile(url) { try verifiedSnapshot(at: url, now: now) }
        }
    }

    // MARK: - 先验证，再替换

    private func writeVerified(_ snapshot: WorkspaceSnapshot, to target: URL, now: Date) throws {
        guard target.isFileURL else { throw FocusDeskError.invalid("备份位置必须是本地文件。") }
        let data = try SnapshotCodec.encode(snapshot)
        let temporary = target.deletingLastPathComponent()
            .appendingPathComponent(".focusdesk-\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: temporary) }

        try data.write(to: temporary, options: .withoutOverwriting)
        let written = try Data(contentsOf: temporary, options: .mappedIfSafe)
        guard written == data else { throw FocusDeskError.persistence("备份写入校验失败，旧快照已保留。") }
        _ = try SnapshotCodec.decode(written, now: now)

        if fileManager.fileExists(atPath: target.path) {
            let values = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw FocusDeskError.persistence("备份目标不是常规文件，旧快照已保留。")
            }
            _ = try fileManager.replaceItemAt(target, withItemAt: temporary)
        } else {
            try fileManager.moveItem(at: temporary, to: target)
        }

        let committed = try Data(contentsOf: target, options: .mappedIfSafe)
        guard committed == data else { throw FocusDeskError.persistence("备份替换校验失败，旧日期快照已保留。") }
        _ = try SnapshotCodec.decode(committed, now: now)
    }

    private func verifiedSnapshot(at url: URL, now: Date) throws -> WorkspaceSnapshot {
        guard url.isFileURL else { throw FocusDeskError.invalid("请选择本地备份文件。") }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw FocusDeskError.invalid("请选择 JSON 备份文件。")
        }
        return try SnapshotCodec.decode(Data(contentsOf: url, options: .mappedIfSafe), now: now)
    }

    private func equivalent(_ first: WorkspaceSnapshot, _ second: WorkspaceSnapshot) -> Bool {
        var normalized = first
        normalized.exportedAt = second.exportedAt
        return normalized == second
    }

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
            throw FocusDeskError.invalid("统计时区无效。")
        }
        let day = DayBoundary(snapshot).day(containing: now)
        guard day.isValid else { throw FocusDeskError.invalid("备份日期超出支持范围。") }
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
            catch { throw Self.fileError(error, operation: "备份已保存，但旧日期快照无法删除") }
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

    // MARK: - 用户文件授权与错误反馈

    private func withSelectedFile<Value>(_ url: URL, operation: () throws -> Value) throws -> Value {
        guard url.isFileURL else { throw FocusDeskError.invalid("请选择本地文件。") }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try operation()
    }

    private func captureError<Value>(_ operation: () throws -> Value) throws -> Value {
        do {
            let value = try operation()
            lastError = nil
            return value
        } catch {
            let wrapped = Self.fileError(error, operation: "无法读写备份文件")
            lastError = wrapped.localizedDescription
            throw wrapped
        }
    }

    private static func fileError(_ error: Error, operation: String) -> FocusDeskError {
        let detail = error as NSError
        logger.error("备份操作失败，错误域：\(detail.domain, privacy: .public)，代码：\(detail.code, privacy: .public)")
        if let known = error as? FocusDeskError { return known }
        return .persistence("\(operation)。请检查文件权限与磁盘空间。错误代码：\(detail.code)。")
    }
}
