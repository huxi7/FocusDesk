/**
 * [INPUT]: 依赖业务快照备份、原子替换和受控文件故障。
 * [OUTPUT]: 验证日期轮换、保护快照、导出和失败保留。
 * [POS]: 文件集成验收；保护恢复前的已保存数据。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("本机备份", .serialized)
@MainActor
struct BackupTests {
    @Test("只保留最近七个备份日期，保护快照和其他文件继续保留")
    func retentionKeepsSevenDatesWithoutDeletingProtection() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let firstDay = testDate("2026-10-01T12:00:00Z")
        let protection = try service.protect(validSnapshot(now: firstDay), now: firstDay)
        let protectionData = try Data(contentsOf: protection)
        let foreign = directory.appendingPathComponent("user-note.json")
        try Data("保留非备份文件".utf8).write(to: foreign)
        var created: [URL] = []
        for day in 0..<9 {
            let now = firstDay.addingTimeInterval(Double(day) * 86_400)
            created.append(try service.backup(validSnapshot(now: now), now: now, force: true))
        }
        #expect(!FileManager.default.fileExists(atPath: created[0].path))
        #expect(!FileManager.default.fileExists(atPath: created[1].path))
        for url in created.suffix(7) { #expect(FileManager.default.fileExists(atPath: url.path)) }
        #expect(try dailyBackups(in: directory).count == 7)
        #expect(try Data(contentsOf: protection) == protectionData)
        #expect(FileManager.default.fileExists(atPath: foreign.path))
        let protected = try service.read(from: protection, now: firstDay.addingTimeInterval(10 * 86_400))
        #expect(protected.sessions.count == 1)
        #expect(protected.sessions.first?.title == "导数练习")
    }

    @Test("同一自然日更新一个快照，恢复数据来自最后一次成功保存")
    func sameDayBackupUpdatesTheExistingDate() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let first = testDate("2026-10-01T12:00:00Z")
        var snapshot = validSnapshot(now: first)
        let firstURL = try service.backup(snapshot, now: first)
        snapshot.sessions[0].note = "同日更新"
        let later = first.addingTimeInterval(60)
        let secondURL = try service.backup(snapshot, now: later)
        #expect(firstURL == secondURL)
        #expect(try dailyBackups(in: directory).count == 1)
        let read = try service.read(from: secondURL, now: later)
        #expect(read.sessions.first?.note == "同日更新")
        #expect(service.lastSuccess == later)
        #expect(service.lastError == nil)
    }

    @Test("新日期写盘失败不先删除旧日期备份")
    func failedWritePreservesAllPreviousBackups() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let first = testDate("2026-10-01T12:00:00Z")
        var saved: [(URL, Data)] = []
        for day in 0..<7 {
            let now = first.addingTimeInterval(Double(day) * 86_400)
            let url = try service.backup(validSnapshot(now: now), now: now, force: true)
            saved.append((url, try Data(contentsOf: url)))
        }
        let lastSuccess = service.lastSuccess
        let nextDay = first.addingTimeInterval(7 * 86_400)
        let blockedTarget = directory.appendingPathComponent("focusdesk-2026-10-08.json", isDirectory: true)
        try FileManager.default.createDirectory(at: blockedTarget, withIntermediateDirectories: false)
        let marker = blockedTarget.appendingPathComponent("keep.txt")
        try Data("阻止目标被替换".utf8).write(to: marker)
        #expect(throws: (any Error).self) { try service.backup(validSnapshot(now: nextDay), now: nextDay, force: true) }
        for (url, data) in saved { #expect(try Data(contentsOf: url) == data) }
        #expect(service.lastSuccess == lastSuccess)
        #expect(service.lastError?.isEmpty == false)
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    @Test("坏快照不能覆盖上一次成功备份")
    func invalidSnapshotDoesNotOverwriteSuccessfulBackup() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let now = testDate("2026-10-01T12:00:00Z")
        var snapshot = validSnapshot(now: now)
        let url = try service.backup(snapshot, now: now)
        let original = try Data(contentsOf: url)
        snapshot.schemaVersion = 999
        #expect(throws: (any Error).self) { try service.backup(snapshot, now: now.addingTimeInterval(60), force: true) }
        #expect(try Data(contentsOf: url) == original)
        #expect(try dailyBackups(in: directory).count == 1)
    }

    @Test("保护快照与手动导出保留运行时刻的一致副本")
    func protectionAndExportDoNotEndTheLiveSession() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let rig = try TestRig(now: testDate("2026-10-01T12:00:00Z"))
        try rig.controller.start(title: "运行中导出", categoryID: nil)
        rig.clock.advance(120)
        let now = rig.clock.read().wall
        let before = rig.controller.snapshot
        let protectedURL = try service.protect(before, now: now)
        let exportURL = directory.appendingPathComponent("selected-export.json")
        try service.export(before, to: exportURL, now: now)
        #expect(rig.controller.snapshot == before)
        #expect(rig.controller.currentSession?.status == .running)
        for url in [protectedURL, exportURL] {
            let copy = try service.read(from: url, now: now.addingTimeInterval(3_600))
            let session = try #require(copy.sessions.first)
            #expect(session.status == .paused)
            #expect(TimeMath.duration(of: session, at: now.addingTimeInterval(3_600)) == 120)
        }
    }

    @Test("备份日期遵循持久化统计时区")
    func backupDateUsesWorkspaceTimeZone() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let now = testDate("2026-10-01T16:30:00Z")
        let url = try service.backup(validSnapshot(now: now), now: now)
        #expect(url.lastPathComponent == "focusdesk-2026-10-02.json")
    }

    private func dailyBackups(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey]).filter {
            $0.lastPathComponent.hasPrefix("focusdesk-") && $0.pathExtension == "json"
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }
}
