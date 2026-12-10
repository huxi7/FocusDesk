/**
 * [INPUT]: 依赖同一 SQLite 连接、V4 快照与 Codable 值类型。
 * [OUTPUT]: 读写目标、倒计时、提醒、账本、最近事项标记和仪式状态 JSON；迁移时补齐旧目标字段。
 * [POS]: 参与调用方事务；JSON 日期保留 Foundation Double 精度，不打开连接或单独提交。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum SQLitePlanStorage {
    static func decodeGoal(_ value: String?) throws -> DailyGoal? {
        try value.map { try decode(DailyGoal.self, from: $0) }
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from value: String) throws -> Value {
        try JSONDecoder().decode(type, from: Data(value.utf8))
    }

    private static func encode<Value: Encodable>(_ value: Value) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    static func upgradeGoals(_ connection: SQLiteConnection) throws {
        for row in try connection.query("SELECT daily_goal, day_start_hour FROM workspace") {
            guard let goal = try decodeGoal(row.optionalText(0)) else { continue }
            // 保留分类引用；完整快照在存储读取边界验证。这里验证迁移新增的约束。
            var validation = WorkspaceSnapshot.empty()
            validation.dayStartHour = Int(try row.integer(1))
            validation.dailyGoal = goal
            validation.dailyGoal?.categoryIDs = nil
            try FocusPlanValidation.validate(validation)
            try connection.execute("UPDATE workspace SET daily_goal = ? WHERE id = 1", [.text(try encode(goal))])
        }
    }

    static func readCountdowns(_ connection: SQLiteConnection) throws -> [CountdownRecord] {
        try connection.query("SELECT id, title, start_day, target_day, is_pinned, is_archived FROM countdowns ORDER BY position").map { row in
            CountdownRecord(id: try row.uuid(0), title: try row.text(1),
                startDay: try CalendarDay(storageValue: row.text(2)),
                targetDay: try CalendarDay(storageValue: row.text(3)),
                isPinned: try row.bool(4), isArchived: try row.bool(5))
        }
    }

    static func writeChanges(from old: WorkspaceSnapshot?, to new: WorkspaceSnapshot, connection: SQLiteConnection) throws {
        if old?.dailyGoal != new.dailyGoal {
            let encoded = try new.dailyGoal.map { try encode($0) }
            try connection.execute("UPDATE workspace SET daily_goal = ? WHERE id = 1", [.optionalText(encoded)])
        }
        if old?.reminderPreferences != new.reminderPreferences {
            try connection.execute("UPDATE workspace SET reminder_preferences = ? WHERE id = 1", [.text(try encode(new.reminderPreferences))])
        }
        if old?.arrivals != new.arrivals {
            try connection.execute("UPDATE workspace SET arrivals = ? WHERE id = 1", [.text(try encode(new.arrivals))])
        }
        if old?.reminderLedger != new.reminderLedger {
            try connection.execute("UPDATE workspace SET reminder_ledger = ? WHERE id = 1", [.text(try encode(new.reminderLedger))])
        }
        if old?.hiddenRecentSessionIDs != new.hiddenRecentSessionIDs {
            try connection.execute("UPDATE workspace SET hidden_recent_sessions = ? WHERE id = 1",
                                   [.text(try encode(new.hiddenRecentSessionIDs))])
        }
        if old?.ritualState != new.ritualState {
            try connection.execute("UPDATE workspace SET ritual_state = ? WHERE id = 1", [.text(try encode(new.ritualState))])
        }
        let retained = Set(new.countdowns.map(\.id))
        for record in old?.countdowns ?? [] where !retained.contains(record.id) {
            try connection.execute("DELETE FROM countdowns WHERE id = ?", [.uuid(record.id)])
        }
        for (position, record) in new.countdowns.enumerated() {
            if let previous = old?.countdowns, previous.indices.contains(position), previous[position] == record { continue }
            try connection.execute("""
                INSERT INTO countdowns (id, title, start_day, target_day, is_pinned, is_archived, position)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET title = excluded.title, start_day = excluded.start_day,
                    target_day = excluded.target_day, is_pinned = excluded.is_pinned,
                    is_archived = excluded.is_archived, position = excluded.position
                """, [.uuid(record.id), .text(record.title), .text(record.startDay.storageValue),
                    .text(record.targetDay.storageValue), .bool(record.isPinned), .bool(record.isArchived), .integer(Int64(position))])
        }
    }
}
