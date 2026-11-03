/**
 * [INPUT]: 依赖业务快照编解码、本地文件原子替换与统计时区。
 * [OUTPUT]: 提供每日备份、恢复保护、用户导出和导入验证。
 * [POS]: Persistence 的文件边界；验证新快照后才淘汰旧日期。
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

    private static let retainedDates = 7
    private static let logger = Logger(subsystem: "FocusDesk", category: "Backup")
    private let directory: URL
    private let fileManager = FileManager.default

    init(directory: URL? = nil) throws {
        do {
            self.directory = try directory ?? AppPaths.backupDirectory()
            try AppPaths.createDirectory(self.directory)
            let files = try fileManager.contentsOfDirectory(
                at: self.directory, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            let now = Date()
            for file in files where Self.isDaily(file) || file.lastPathComponent.hasPrefix("protection-") {
                guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                      let snapshot = try? SnapshotCodec.decode(data, now: now) else { continue }
                lastSuccess = max(lastSuccess ?? snapshot.exportedAt, snapshot.exportedAt)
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
            if !force, let previous = try? verifiedSnapshot(at: target, now: now),
               equivalent(previous, frozen) {
                lastSuccess = max(lastSuccess ?? previous.exportedAt, previous.exportedAt)
            } else {
                try writeVerified(frozen, to: target, now: now)
                lastSuccess = now
            }
            // 成功快照已经存在，删除失败只会多留文件。
            try pruneDailyBackups(now: now)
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

    // MARK: - 按统计时区保留日期

    private func dailyName(_ snapshot: WorkspaceSnapshot, at now: Date) throws -> String {
        guard let timeZone = TimeZone(identifier: snapshot.timeZoneIdentifier) else {
            throw FocusDeskError.invalid("统计时区无效。")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: now)
        guard let year = components.year, (1...9999).contains(year),
              let month = components.month, let day = components.day else {
            throw FocusDeskError.invalid("备份日期超出支持范围。")
        }
        return String(format: "focusdesk-%04d-%02d-%02d.json", year, month, day)
    }

    private func pruneDailyBackups(now: Date) throws {
        let candidates = try fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        // 损坏文件不冒充成功备份，也不触发删除更多有效日期。
        let verified = candidates.filter { candidate in
            Self.isDaily(candidate) && (try? verifiedSnapshot(at: candidate, now: now)) != nil
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in verified.dropFirst(Self.retainedDates) {
            do { try fileManager.removeItem(at: old) }
            catch { throw Self.fileError(error, operation: "备份已保存，但旧日期快照无法删除") }
        }
    }

    private static func isDaily(_ url: URL) -> Bool {
        url.lastPathComponent.range(
            of: #"^focusdesk-[0-9]{4}-[0-9]{2}-[0-9]{2}\.json$"#,
            options: .regularExpression
        ) != nil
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
