/**
 * [INPUT]: 依赖同一 SQLite 连接、日期值类型与计划快照。
 * [OUTPUT]: 提供每日目标和倒计时的读取与差量写入。
 * [POS]: 参与调用方事务；不打开连接，不单独提交。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum SQLitePlanStorage {
    static func decodeGoal(_ value: String?) throws -> DailyGoal? {
        try value.map { try JSONDecoder().decode(DailyGoal.self, from: Data($0.utf8)) }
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
            let encoded = try new.dailyGoal.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
            try connection.execute("UPDATE workspace SET daily_goal = ? WHERE id = 1", [.optionalText(encoded)])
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
