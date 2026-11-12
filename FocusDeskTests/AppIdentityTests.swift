/**
 * [INPUT]: 依赖 AppIdentity、AppPaths、真实 SQLite 与备份服务。
 * [OUTPUT]: 验证原库保留、开发记录隔离与同日备份互不覆盖。
 * [POS]: 应用身份集成验收；所有路径位于独占临时目录。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("开发与日常版隔离", .serialized)
@MainActor
struct AppIdentityTests {
    @Test("未打包和未知应用标识不能进入日常版数据目录")
    func unrecognizedBundlesUseDevelopmentStorage() {
        for identifier in [nil, "", "local.focusdesk.app.dev", "org.swift.swift-testing"] as [String?] {
            let identity = AppIdentity(bundleIdentifier: identifier)
            #expect(identity == .development)
            #expect(identity.dataDirectoryName != AppIdentity.production.dataDirectoryName)
        }
    }

    @Test("日常版沿用原库，开发版的保存与同日备份不覆盖原记录")
    func developmentWritesPreserveProductionData() async throws {
        let support = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: support) }
        let now = testDate("2026-10-01T12:00:00Z")
        let original = validSnapshot(now: now)
        let legacyDirectory = support.appendingPathComponent("FocusDesk", isDirectory: true)
        let legacyURL = legacyDirectory.appendingPathComponent("Workspace.sqlite")
        let legacyStore = try SQLiteSessionStore(url: legacyURL)
        try legacyStore.save(original)
        let productionBackup = try BackupService(directory: legacyDirectory.appendingPathComponent("Backups"))
        let originalBackupURL = try await productionBackup.backup(original, now: now)
        let originalBackup = try Data(contentsOf: originalBackupURL)

        let production = AppIdentity(bundleIdentifier: "local.focusdesk.app")
        let productionDirectory = try AppPaths.dataDirectory(for: production, applicationSupport: support)
        #expect(productionDirectory == legacyDirectory)
        let productionStore = try SQLiteSessionStore(url: productionDirectory.appendingPathComponent("Workspace.sqlite"))
        #expect(try productionStore.load() == original)

        let development = AppIdentity(bundleIdentifier: "local.focusdesk.app.dev")
        let developmentDirectory = try AppPaths.dataDirectory(for: development, applicationSupport: support)
        let developmentURL = developmentDirectory.appendingPathComponent("Workspace.sqlite")
        let developmentStore = try SQLiteSessionStore(url: developmentURL)
        #expect(try developmentStore.load().sessions.isEmpty)
        var changed = original
        changed.sessions[0].title = "仅用于开发的记录"
        try developmentStore.save(changed)
        let developmentBackup = try BackupService(directory: developmentDirectory.appendingPathComponent("Backups"))
        let developmentBackupURL = try await developmentBackup.backup(changed, now: now)

        #expect(try SQLiteSessionStore(url: developmentURL).load() == changed)
        #expect(try productionStore.load() == original)
        #expect(developmentBackupURL != originalBackupURL)
        #expect(try Data(contentsOf: originalBackupURL) == originalBackup)
        #expect(try await developmentBackup.read(from: developmentBackupURL, now: now).sessions[0].title == changed.sessions[0].title)
    }
}
