/**
 * [INPUT]: 依赖真实 SQLite、独立故障注入连接和 V1 结构样本。
 * [OUTPUT]: 验证增量迁移、跨模块事务回滚与完整计划备份。
 * [POS]: 每项仅使用临时数据库；不触及开发或日常数据。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("计划存储与迁移", .serialized)
@MainActor
struct PlanPersistenceTests {
    @Test("V1 SQLite 原子迁移后记录逐字段相同")
    func legacyDatabaseMigrates() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let expected = validSnapshot()
        try makeV1(expected, at: url)
        let migrated = try SQLiteSessionStore(url: url).load()
        #expect(migrated == expected)
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["2"])
        #expect(try SQLiteTestAccess.strings("PRAGMA quick_check", at: url) == ["ok"])
    }

    @Test("迁移中途失败不留下半张新表或新版本号")
    func migrationFailureRollsBackDDL() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let original = validSnapshot()
        try makeV1(original, at: url)
        try SQLiteTestAccess.execute("CREATE TRIGGER abort_migration BEFORE UPDATE ON workspace BEGIN SELECT RAISE(ABORT, 'test'); END", at: url)
        #expect(throws: FocusDeskError.self) { _ = try SQLiteSessionStore(url: url) }
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["1"])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM sqlite_schema WHERE name = 'countdowns'", at: url) == ["0"])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM pragma_table_info('workspace') WHERE name = 'daily_goal'", at: url) == ["0"])
        try SQLiteTestAccess.execute("DROP TRIGGER abort_migration", at: url)
        #expect(try SQLiteSessionStore(url: url).load() == original)
    }

    @Test("目标和倒计时在 SQLite 重开、JSON 和替换后相同")
    func fullRoundTrip() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        var expected = validSnapshot()
        expected.dailyGoal = DailyGoal(targetSeconds: 7200, categoryIDs: [expected.categories[0].id])
        expected.countdowns = [CountdownRecord(title: "四级", startDay: CalendarDay(year: 2026, month: 11, day: 2), targetDay: CalendarDay(year: 2026, month: 12, day: 12))]
        try write(expected, at: url)
        #expect(try SQLiteSessionStore(url: url).load() == expected)
        let restored = try SnapshotCodec.decode(SnapshotCodec.encode(expected), now: expected.exportedAt)
        #expect(restored == expected)
        let backup = try BackupService(directory: directory.appendingPathComponent("Backups"))
        let exported = directory.appendingPathComponent("export.json")
        try backup.export(expected, to: exported, now: expected.exportedAt)
        #expect(try backup.read(from: exported, now: expected.exportedAt) == expected)
        let rig = try TestRig(now: expected.exportedAt)
        try rig.controller.replace(with: restored)
        #expect(rig.controller.snapshot == restored)
    }

    @Test("计划写入失败连同本次记录变更全部回滚")
    func planWriteFailureRollsBackOtherRows() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let store = try SQLiteSessionStore(url: url)
        let before = validSnapshot()
        try store.save(before)
        var candidate = before
        candidate.sessions[0].note = "不应单独保存"
        candidate.dailyGoal = DailyGoal()
        candidate.countdowns = [CountdownRecord(title: "日期", startDay: CalendarDay(year: 2026, month: 11, day: 2), targetDay: CalendarDay(year: 2026, month: 11, day: 5))]
        try SQLiteTestAccess.execute("CREATE TRIGGER abort_plan AFTER INSERT ON countdowns BEGIN SELECT RAISE(ABORT, 'test'); END", at: url)
        #expect(throws: FocusDeskError.self) { try store.save(candidate) }
        #expect(try SQLiteSessionStore(url: url).load() == before)
        try SQLiteTestAccess.execute("DROP TRIGGER abort_plan", at: url)
        try store.save(candidate)
        #expect(try SQLiteSessionStore(url: url).load() == candidate)
    }

    private func write(_ snapshot: WorkspaceSnapshot, at url: URL) throws {
        let store = try SQLiteSessionStore(url: url)
        try store.save(snapshot)
    }

    private func makeV1(_ snapshot: WorkspaceSnapshot, at url: URL) throws {
        try write(snapshot, at: url)
        try SQLiteTestAccess.execute("ALTER TABLE workspace DROP COLUMN daily_goal; DROP TABLE countdowns; UPDATE workspace SET schema_version = 1; PRAGMA user_version = 1;", at: url)
    }
}
