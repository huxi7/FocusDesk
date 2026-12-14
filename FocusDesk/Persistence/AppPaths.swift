/**
 * [INPUT]: 依赖 L10n、Foundation 的用户数据目录与 AppIdentity。
 * [OUTPUT]: 提供各版本独立的 Workspace.sqlite 与备份路径。
 * [POS]: Persistence 的路径入口；日常版沿用原库位置。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum AppPaths {
    static func dataDirectory(
        for identity: AppIdentity = .current,
        applicationSupport: URL? = nil
    ) throws -> URL {
        let support = try applicationSupport ?? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = support.appendingPathComponent(identity.dataDirectoryName, isDirectory: true)
        try createDirectory(directory)
        return directory
    }

    static func backupDirectory() throws -> URL {
        let directory = try dataDirectory().appendingPathComponent("Backups", isDirectory: true)
        try createDirectory(directory)
        return directory
    }

    static func storeURL() throws -> URL {
        try dataDirectory().appendingPathComponent("Workspace.sqlite")
    }

    static func createDirectory(_ url: URL) throws {
        guard url.isFileURL else { throw FocusDeskError.invalid(L10n.text("存储位置必须是本地文件。", "Storage must be a local file.")) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}
