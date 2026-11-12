/**
 * [INPUT]: 依赖真实 SQLite、独立故障注入连接和 V1–V4 结构样本。
 * [OUTPUT]: 验证 V1–V4 到 V5 的增量迁移与分类补色、迁移失败回滚、跨模块事务回滚与完整计划备份。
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
        let expected = validSnapshot(now: testDate("2026-11-02T12:00:00Z").addingTimeInterval(0.123456))
        try makeV1(expected, at: url)
        let migrated = try SQLiteSessionStore(url: url).load()
        #expect(migrated == expected)
        #expect(migrated.dayStartHour == DayBoundary.defaultStartHour)
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["5"])
        #expect(try SQLiteTestAccess.strings("PRAGMA quick_check", at: url) == ["ok"])
    }

    @Test("V2 SQLite 原子迁移到 V4，日界取 04:00，记录不改写")
    func v2DatabaseMigrates() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        var expected = validSnapshot(now: testDate("2026-11-02T12:00:00Z").addingTimeInterval(0.123456))
        expected.dailyGoal = DailyGoal(targetSeconds: 7200)
        expected.countdowns = [CountdownRecord(title: "四级", startDay: CalendarDay(year: 2026, month: 11, day: 2),
                                               targetDay: CalendarDay(year: 2026, month: 12, day: 12))]
        try makeV2(expected, at: url)
        let rows = try SQLiteTestAccess.strings("SELECT id || started_at || ended_at FROM segments ORDER BY position", at: url)
        let migrated = try SQLiteSessionStore(url: url).load()
        #expect(migrated == expected)
        #expect(migrated.dayStartHour == 4)
        #expect(try SQLiteTestAccess.strings("SELECT id || started_at || ended_at FROM segments ORDER BY position", at: url) == rows)
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["5"])
        #expect(try SQLiteTestAccess.strings("SELECT schema_version || '/' || day_start_hour FROM workspace", at: url) == ["5/4"])
        #expect(try SQLiteTestAccess.strings("PRAGMA quick_check", at: url) == ["ok"])
        #expect(try SQLiteTestAccess.strings("PRAGMA foreign_key_check", at: url).isEmpty)
        // 越界日界由列约束拒绝。
        #expect(throws: (any Error).self) {
            try SQLiteTestAccess.execute("UPDATE workspace SET day_start_hour = 7", at: url)
        }
    }

    @Test("V2 迁移失败同时回滚新列与版本号")
    func v2MigrationFailureRollsBack() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let original = validSnapshot()
        try makeV2(original, at: url)
        try SQLiteTestAccess.execute("CREATE TRIGGER abort_migration BEFORE UPDATE ON workspace BEGIN SELECT RAISE(ABORT, 'test'); END", at: url)
        #expect(throws: FocusDeskError.self) { _ = try SQLiteSessionStore(url: url) }
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["2"])
        #expect(try SQLiteTestAccess.strings("SELECT schema_version FROM workspace", at: url) == ["2"])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM pragma_table_info('workspace') WHERE name = 'day_start_hour'", at: url) == ["0"])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM pragma_table_info('workspace') WHERE name IN ('reminder_preferences', 'next_first_task', 'arrivals')", at: url) == ["0"])
        try SQLiteTestAccess.execute("DROP TRIGGER abort_migration", at: url)
        #expect(try SQLiteSessionStore(url: url).load() == original)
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
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM pragma_table_info('workspace') WHERE name = 'day_start_hour'", at: url) == ["0"])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM pragma_table_info('workspace') WHERE name IN ('reminder_preferences', 'next_first_task', 'arrivals')", at: url) == ["0"])
        try SQLiteTestAccess.execute("DROP TRIGGER abort_migration", at: url)
        #expect(try SQLiteSessionStore(url: url).load() == original)
    }

    @Test("目标和倒计时在 SQLite 重开、JSON 和替换后相同")
    func fullRoundTrip() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        var expected = validSnapshot()
        expected.dailyGoal = DailyGoal(targetSeconds: 7200, categoryIDs: [expected.categories[0].id])
        expected.countdowns = [CountdownRecord(title: "四级", startDay: CalendarDay(year: 2026, month: 11, day: 2), targetDay: CalendarDay(year: 2026, month: 12, day: 12))]
        expected.dailyGoal?.floorSeconds = 1800
        expected.dailyGoal?.endOfDayMinutes = 22 * 60 + 15
        expected.reminderPreferences.showsTitle = false
        expected.reminderPreferences.idleDisplay = .todayTotal
        expected.reminderPreferences.pausedDisplay = .sessionTotal
        expected.reminderPreferences.alertStyle = .dot
        expected.reminderPreferences.startReminderEnabled = false
        expected.reminderPreferences.startReminderMinutes = 65
        expected.reminderPreferences.pauseReminderEnabled = false
        expected.reminderPreferences.pauseReminderMinutes = 19
        expected.reminderPreferences.escalationMinutes = 12
        expected.reminderPreferences.paceColorEnabled = false
        expected.reminderPreferences.paceMode = .manual
        expected.reminderPreferences.manualAttentionPercent = 35
        expected.reminderPreferences.manualCriticalPercent = 75
        expected.reminderPreferences.wrapUpEnabled = false
        expected.reminderPreferences.wrapUpLeadMinutes = 0
        let day = DayBoundary(expected).day(containing: expected.exportedAt)
        expected.nextFirstTask = NextFirstTask(day: day.adding(days: 1), title: "继续复习")
        expected.arrivals = [ArrivalRecord(day: day, arrivedAt: expected.exportedAt.addingTimeInterval(-7200))]
        try write(expected, at: url)
        #expect(try SQLiteSessionStore(url: url).load() == expected)
        let restored = try SnapshotCodec.decode(SnapshotCodec.encode(expected), now: expected.exportedAt)
        #expect(restored == expected)
        let backup = try BackupService(directory: directory.appendingPathComponent("Backups"))
        let exported = directory.appendingPathComponent("export.json")
        try await backup.export(expected, to: exported, now: expected.exportedAt)
        #expect(try await backup.read(from: exported, now: expected.exportedAt) == expected)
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

    @Test("V3 小目标迁移补齐保底与收工，片段保持原始精度")
    func v3SmallGoalMigration() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        var expected = validSnapshot(now: testDate("2026-11-02T12:00:00Z").addingTimeInterval(0.123456))
        expected.dailyGoal = DailyGoal(targetSeconds: 1800)
        expected.dayStartHour = 6
        try makeV3(expected, at: url)
        let rows = try SQLiteTestAccess.strings("SELECT id || started_at || ended_at FROM segments ORDER BY position", at: url)
        let result = try SQLiteSessionStore(url: url).load()
        #expect(result == expected)
        #expect(result.dailyGoal?.floorSeconds == 1800)
        #expect(try SQLiteTestAccess.strings("SELECT id || started_at || ended_at FROM segments ORDER BY position", at: url) == rows)
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["5"])
        #expect(try SQLiteTestAccess.strings("SELECT schema_version FROM workspace", at: url) == ["5"])
        #expect(try SQLiteTestAccess.strings("SELECT json_extract(daily_goal, '$.floorSeconds') || '/' || json_extract(daily_goal, '$.endOfDayMinutes') FROM workspace", at: url) == ["1800/1410"])
    }

    @Test("V4 迁移到 V5 按创建顺序补齐分类颜色，其余字段不变")
    func v4DatabaseMigrates() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let now = testDate("2026-11-02T12:00:00Z").addingTimeInterval(0.123456)
        var expected = validSnapshot(now: now)
        // V4 库没有 color_token 列，三个分类都要补色；数组顺序与创建顺序一致。
        let math = expected.categories[0]
        let early = CategoryRecord(name: "英语", createdAt: now.addingTimeInterval(-9_000), updatedAt: now.addingTimeInterval(-9_000))
        let late = CategoryRecord(name: "开发", createdAt: now.addingTimeInterval(-1_000), updatedAt: now.addingTimeInterval(-1_000))
        expected.categories = [early, math, late]
        try makeV4(expected, at: url)

        let migrated = try SQLiteSessionStore(url: url).load()
        #expect(migrated.categories.map(\.colorToken) == ["blue", "purple", "orange"])
        #expect(migrated.categories.map(\.name) == ["英语", "数学", "开发"])
        #expect(migrated.sessions == expected.sessions)
        #expect(migrated.exportedAt == expected.exportedAt)
        #expect(migrated.dayStartHour == expected.dayStartHour)
        #expect(migrated.ritualState == RitualState())
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["5"])
        #expect(try SQLiteTestAccess.strings("SELECT schema_version FROM workspace", at: url) == ["5"])
        #expect(try SQLiteTestAccess.strings("PRAGMA quick_check", at: url) == ["ok"])
        #expect(try SQLiteTestAccess.strings("PRAGMA foreign_key_check", at: url).isEmpty)
        // 补齐后的令牌写回数据库，重开不再变化。
        try SQLiteSessionStore(url: url).save(migrated)
        #expect(try SQLiteSessionStore(url: url).load().categories.map(\.colorToken) == ["blue", "purple", "orange"])
    }

    @Test("V3 迁移失败回滚新增列、目标 JSON 与双版本")
    func v3MigrationFailureRollsBack() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        var expected = validSnapshot()
        expected.dailyGoal = DailyGoal(targetSeconds: 3600)
        try makeV3(expected, at: url)
        let goal = try SQLiteTestAccess.strings("SELECT daily_goal FROM workspace", at: url)
        // 在目标 JSON 已补齐后拒绝最后的版本更新，验证整个事务的回滚。
        try SQLiteTestAccess.execute("CREATE TRIGGER abort_migration BEFORE UPDATE OF schema_version ON workspace BEGIN SELECT RAISE(ABORT, 'test'); END", at: url)
        #expect(throws: FocusDeskError.self) { _ = try SQLiteSessionStore(url: url) }
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["3"])
        #expect(try SQLiteTestAccess.strings("SELECT schema_version FROM workspace", at: url) == ["3"])
        #expect(try SQLiteTestAccess.strings("SELECT daily_goal FROM workspace", at: url) == goal)
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM pragma_table_info('workspace') WHERE name IN ('reminder_preferences', 'next_first_task', 'arrivals')", at: url) == ["0"])
        try SQLiteTestAccess.execute("DROP TRIGGER abort_migration", at: url)
        #expect(try SQLiteSessionStore(url: url).load() == expected)
    }

    @Test("V3 非法显式保底导致迁移回滚，不修剪原 JSON")
    func invalidGoalRollsBackMigration() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        var snapshot = validSnapshot()
        snapshot.dailyGoal = DailyGoal(targetSeconds: 1800)
        try makeV3(snapshot, at: url)
        try SQLiteTestAccess.execute("UPDATE workspace SET daily_goal = json_set(daily_goal, '$.floorSeconds', 7200)", at: url)
        let original = try SQLiteTestAccess.strings("SELECT daily_goal FROM workspace", at: url)
        #expect(throws: FocusDeskError.self) { _ = try SQLiteSessionStore(url: url) }
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["3"])
        #expect(try SQLiteTestAccess.strings("SELECT daily_goal FROM workspace", at: url) == original)
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM pragma_table_info('workspace') WHERE name = 'arrivals'", at: url) == ["0"])
    }

    @Test("提醒写入失败回滚同一事务中的目标与片段")
    func reminderFailureRollsBackAllRows() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let store = try SQLiteSessionStore(url: url)
        let before = validSnapshot()
        try store.save(before)
        var next = before
        next.dailyGoal = DailyGoal()
        next.sessions[0].segments[0].startedAt.addTimeInterval(1)
        next.reminderPreferences.pauseReminderMinutes = 20
        next.nextFirstTask = NextFirstTask(day: DayBoundary(next).day(containing: next.exportedAt), title: "复习")
        next.arrivals = [ArrivalRecord(day: DayBoundary(next).day(containing: next.exportedAt), arrivedAt: next.exportedAt)]
        try SQLiteTestAccess.execute("CREATE TRIGGER abort_arrival BEFORE UPDATE OF arrivals ON workspace BEGIN SELECT RAISE(ABORT, 'test'); END", at: url)
        #expect(throws: FocusDeskError.self) { try store.save(next) }
        #expect(try SQLiteSessionStore(url: url).load() == before)
        try SQLiteTestAccess.execute("DROP TRIGGER abort_arrival", at: url)
        try store.save(next)
        #expect(try SQLiteSessionStore(url: url).load() == next)
    }

    @Test("旧库完整快照校验失败回滚迁移结构和版本", arguments: [1, 2, 3], ["timeZone", "category"])
    func invalidLegacySnapshotRollsBackMigration(version: Int, field: String) throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        switch version {
        case 1: try makeV1(validSnapshot(), at: url)
        case 2: try makeV2(validSnapshot(), at: url)
        default: try makeV3(validSnapshot(), at: url)
        }
        if field == "timeZone" { try SQLiteTestAccess.execute("UPDATE workspace SET time_zone_identifier = 'Unknown/NoCity'", at: url) }
        else { try SQLiteTestAccess.execute("UPDATE categories SET name = ' 数学 '", at: url) }
        let original = try SQLiteTestAccess.strings("SELECT id || started_at || ended_at FROM segments ORDER BY position", at: url)
        #expect(throws: FocusDeskError.self) { _ = try SQLiteSessionStore(url: url) }
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == [String(version)])
        #expect(try SQLiteTestAccess.strings("SELECT schema_version FROM workspace", at: url) == [String(version)])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM pragma_table_info('workspace') WHERE name IN ('reminder_preferences', 'next_first_task', 'arrivals')", at: url) == ["0"])
        #expect(try SQLiteTestAccess.strings("SELECT id || started_at || ended_at FROM segments ORDER BY position", at: url) == original)
        if version == 1 {
            #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM sqlite_schema WHERE name = 'countdowns'", at: url) == ["0"])
        }
    }

    private func write(_ snapshot: WorkspaceSnapshot, at url: URL) throws {
        let store = try SQLiteSessionStore(url: url)
        try store.save(snapshot)
    }

    private func makeV1(_ snapshot: WorkspaceSnapshot, at url: URL) throws {
        try makeV2(snapshot, at: url)
        try SQLiteTestAccess.execute("ALTER TABLE workspace DROP COLUMN daily_goal; DROP TABLE countdowns; UPDATE workspace SET schema_version = 1; PRAGMA user_version = 1;", at: url)
    }

    /// 逐级移除新增列，样本保留真实旧版元数据与目标 JSON。
    private func makeV2(_ snapshot: WorkspaceSnapshot, at url: URL) throws {
        try makeV3(snapshot, at: url)
        try SQLiteTestAccess.execute("ALTER TABLE workspace DROP COLUMN day_start_hour; UPDATE workspace SET schema_version = 2; PRAGMA user_version = 2;", at: url)
    }

    private func makeV3(_ snapshot: WorkspaceSnapshot, at url: URL) throws {
        try write(snapshot, at: url)
        try SQLiteTestAccess.execute("""
            ALTER TABLE categories DROP COLUMN color_token;
            ALTER TABLE workspace DROP COLUMN reminder_preferences;
            ALTER TABLE workspace DROP COLUMN next_first_task;
            ALTER TABLE workspace DROP COLUMN arrivals;
            ALTER TABLE workspace DROP COLUMN reminder_ledger;
            ALTER TABLE workspace DROP COLUMN ritual_state;
            UPDATE workspace SET daily_goal = json_remove(daily_goal, '$.floorSeconds', '$.endOfDayMinutes'), schema_version = 3;
            PRAGMA user_version = 3;
            """, at: url)
    }

    private func makeV4(_ snapshot: WorkspaceSnapshot, at url: URL) throws {
        try write(snapshot, at: url)
        try SQLiteTestAccess.execute("""
            ALTER TABLE categories DROP COLUMN color_token;
            ALTER TABLE workspace DROP COLUMN ritual_state;
            UPDATE workspace SET schema_version = 4;
            PRAGMA user_version = 4;
            """, at: url)
    }

}
