/**
 * [INPUT]: 依赖 L10n、SQLiteConnection 的事务、PRAGMA 查询与存储提供的完整快照校验。
 * [OUTPUT]: 提供 V5 六表结构；V1–V4 原子升级，旧库原子补齐账本与最近事项列。
 * [POS]: SQLite 唯一结构定义；完整快照校验先于迁移提交，失败回滚 DDL、目标 JSON 与版本。
 *        V5 迁移按创建顺序为分类补齐颜色令牌。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum SQLiteSchema {
    static let version: Int64 = 5
    static let applicationID: Int64 = 0x4644534B
    private static let tableNames: Set<String> = ["categories", "sessions", "segments", "workspace", "recovery", "countdowns"]

    static func prepare(_ connection: SQLiteConnection, inMemory: Bool, validateMigration: () throws -> Void) throws {
        let identity = try connection.integer("PRAGMA application_id")
        let existingVersion = try connection.integer("PRAGMA user_version")
        let objects = try connection.query("SELECT name FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%'")
        let isEmpty = identity == 0 && existingVersion == 0 && objects.isEmpty
        if !isEmpty {
            guard identity == applicationID, (1...version).contains(existingVersion) else {
                throw FocusDeskError.persistence(L10n.text("数据库身份或版本不受支持。原有文件已保留。", "Unsupported database ID or version. The original file is intact."))
            }
            try verifyIntegrity(connection)
            let tables = try connection.query("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
            let expected = existingVersion == 1 ? tableNames.subtracting(["countdowns"]) : tableNames
            guard try Set(tables.map { try $0.text(0) }) == expected else {
                throw FocusDeskError.persistence(L10n.text("数据库结构与版本不一致。原有数据已保留。", "The database structure doesn’t match its version. Your data is intact."))
            }
        }

        try connection.execute("PRAGMA foreign_keys = ON")
        guard try connection.integer("PRAGMA foreign_keys") == 1 else {
            throw FocusDeskError.persistence(L10n.text("数据库无法启用外键约束。", "Couldn’t enable foreign keys."))
        }
        let journal = try connection.query(inMemory ? "PRAGMA journal_mode = MEMORY" : "PRAGMA journal_mode = WAL")
        guard journal.count == 1, try journal[0].text(0) == (inMemory ? "memory" : "wal") else {
            throw FocusDeskError.persistence(L10n.text("数据库无法启用要求的日志模式。", "Couldn’t enable the required database journal mode."))
        }
        try connection.execute("PRAGMA synchronous = FULL")
        guard try connection.integer("PRAGMA synchronous") == 2 else {
            throw FocusDeskError.persistence(L10n.text("数据库无法启用完整写入同步。", "Couldn’t enable full write synchronization."))
        }
        if isEmpty {
            try connection.transaction(immediate: true) {
                for statement in createStatements + upgradeStatements(from: 1) + [addHiddenRecents] { try connection.execute(statement) }
                try connection.execute("PRAGMA application_id = 0x4644534B")
                try connection.execute("PRAGMA user_version = \(version)")
            }
        }
        let columns = try connection.query("SELECT name FROM pragma_table_info('workspace')")
        let hasLedger = try columns.contains { try $0.text(0) == "reminder_ledger" }
        let hasHiddenRecents = try columns.contains { try $0.text(0) == "hidden_recent_sessions" }
        if !isEmpty && (existingVersion < version || !hasLedger || !hasHiddenRecents) {
            // DDL、数据版本与 user_version 同处一个事务，失败时全部回滚。
            try connection.transaction(immediate: true) {
                for statement in upgradeStatements(from: existingVersion) { try connection.execute(statement) }
                if !hasHiddenRecents { try connection.execute(addHiddenRecents) }
                if existingVersion >= 4 && !hasLedger {
                    try connection.execute("ALTER TABLE workspace ADD COLUMN reminder_ledger TEXT NOT NULL DEFAULT '[]'")
                }
                if existingVersion < version {
                    try assignCategoryColors(connection)
                    try SQLitePlanStorage.upgradeGoals(connection)
                    try connection.execute("UPDATE workspace SET schema_version = \(version)")
                    try connection.execute("PRAGMA user_version = \(version)")
                }
                try validateMigration()
            }
        }
        try verifyIdentity(connection)
        let tables = try connection.query("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
        guard try Set(tables.map { try $0.text(0) }) == tableNames else {
            throw FocusDeskError.persistence(L10n.text("数据库结构与版本不一致。原有数据已保留。", "The database structure doesn’t match its version. Your data is intact."))
        }
        try verifyIntegrity(connection)
    }

    /// V5 迁移：按创建顺序为缺少颜色的分类分配令牌。已有令牌保持不动。
    /// 与 CategoryPalette.assignMissing 同一条规则，顺序由 created_at 与 rowid 决定。
    private static func assignCategoryColors(_ connection: SQLiteConnection) throws {
        let rows = try connection.query("SELECT id, color_token FROM categories ORDER BY created_at, rowid")
        var assigned = try rows.compactMap { try $0.optionalText(1) }
        for row in rows {
            guard try row.optionalText(1) == nil else { continue }
            let token = CategoryPalette.nextToken(existing: assigned)
            try connection.execute("UPDATE categories SET color_token = ? WHERE id = ?", [.text(token), .uuid(try row.uuid(0))])
            assigned.append(token)
        }
    }

    private static func verifyIntegrity(_ connection: SQLiteConnection) throws {
        let integrity = try connection.query("PRAGMA quick_check(1)")
        guard integrity.count == 1, try integrity[0].text(0) == "ok",
              try connection.query("PRAGMA foreign_key_check").isEmpty else {
            throw FocusDeskError.persistence(L10n.text("数据库完整性检查失败。原有数据已保留。", "Database integrity check failed. Your data is intact."))
        }
    }

    static func verifyIdentity(_ connection: SQLiteConnection) throws {
        guard try connection.integer("PRAGMA application_id") == applicationID else {
            throw FocusDeskError.persistence(L10n.text("所选文件不是 FocusDesk 数据库。原有文件已保留。", "The selected file isn’t a FocusDesk database. The original file is intact."))
        }
        guard try connection.integer("PRAGMA user_version") == version else {
            throw FocusDeskError.persistence(L10n.text("数据库版本不受支持。原有文件已保留。", "Unsupported database version. The original file is intact."))
        }
    }

    // MARK: - 增量迁移

    /// 从指定版本升到当前版本所需的语句；新建库从 V1 结构起步，与旧库走同一条路径。
    private static func upgradeStatements(from existing: Int64) -> [String] {
        (existing < 2 ? v2Statements : []) + (existing < 3 ? v3Statements : [])
            + (existing < 4 ? v4Statements : []) + (existing < 5 ? v5Statements : [])
    }

    private static let addHiddenRecents = "ALTER TABLE workspace ADD COLUMN hidden_recent_sessions TEXT NOT NULL DEFAULT '[]'"

    private static let v5Statements = [
        "ALTER TABLE categories ADD COLUMN color_token TEXT",
        "ALTER TABLE workspace ADD COLUMN ritual_state TEXT NOT NULL DEFAULT '{}'"
    ]

    private static let v4Statements = [
        "ALTER TABLE workspace ADD COLUMN reminder_preferences TEXT NOT NULL DEFAULT '{}'",
        "ALTER TABLE workspace ADD COLUMN next_first_task TEXT",
        "ALTER TABLE workspace ADD COLUMN arrivals TEXT NOT NULL DEFAULT '[]'",
        "ALTER TABLE workspace ADD COLUMN reminder_ledger TEXT NOT NULL DEFAULT '[]'"
    ]

    private static let v3Statements = [
        "ALTER TABLE workspace ADD COLUMN day_start_hour INTEGER NOT NULL DEFAULT 4 CHECK(day_start_hour BETWEEN 0 AND 6)"
    ]

    private static let v2Statements = [
        "ALTER TABLE workspace ADD COLUMN daily_goal TEXT",
        """
        CREATE TABLE countdowns (
            id TEXT PRIMARY KEY NOT NULL COLLATE NOCASE,
            title TEXT NOT NULL CHECK(length(trim(title)) > 0),
            start_day TEXT NOT NULL,
            target_day TEXT NOT NULL CHECK(target_day >= start_day),
            is_pinned INTEGER NOT NULL CHECK(is_pinned IN (0, 1)),
            is_archived INTEGER NOT NULL CHECK(is_archived IN (0, 1)),
            position INTEGER NOT NULL CHECK(position >= 0)
        ) STRICT
        """
    ]

    // MARK: - V1 不可变结构

    private static let createStatements = [
        """
        CREATE TABLE categories (
            id TEXT PRIMARY KEY NOT NULL COLLATE NOCASE,
            name TEXT NOT NULL CHECK(length(trim(name)) > 0),
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            is_archived INTEGER NOT NULL CHECK(is_archived IN (0, 1)),
            position INTEGER NOT NULL CHECK(position >= 0)
        ) STRICT
        """,
        """
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY NOT NULL COLLATE NOCASE,
            title TEXT NOT NULL CHECK(length(trim(title)) > 0),
            category_id TEXT REFERENCES categories(id) DEFERRABLE INITIALLY DEFERRED,
            note TEXT NOT NULL,
            status TEXT NOT NULL CHECK(status IN ('running', 'paused', 'ended')),
            created_at REAL NOT NULL,
            ended_at REAL,
            updated_at REAL NOT NULL,
            source TEXT NOT NULL CHECK(source IN ('timer', 'manual')),
            is_edited INTEGER NOT NULL CHECK(is_edited IN (0, 1)),
            position INTEGER NOT NULL CHECK(position >= 0),
            CHECK((status = 'ended' AND ended_at IS NOT NULL) OR (status != 'ended' AND ended_at IS NULL))
        ) STRICT
        """,
        """
        CREATE TABLE segments (
            id TEXT PRIMARY KEY NOT NULL COLLATE NOCASE,
            session_id TEXT NOT NULL REFERENCES sessions(id) DEFERRABLE INITIALLY DEFERRED,
            started_at REAL NOT NULL,
            ended_at REAL,
            source TEXT NOT NULL CHECK(source IN ('timer', 'manual')),
            is_edited INTEGER NOT NULL CHECK(is_edited IN (0, 1)),
            position INTEGER NOT NULL CHECK(position >= 0),
            CHECK(ended_at IS NULL OR ended_at > started_at)
        ) STRICT
        """,
        """
        CREATE TABLE workspace (
            id INTEGER PRIMARY KEY CHECK(id = 1),
            schema_version INTEGER NOT NULL CHECK(schema_version > 0),
            exported_at REAL NOT NULL,
            time_zone_identifier TEXT NOT NULL CHECK(length(time_zone_identifier) > 0)
        ) STRICT
        """,
        """
        CREATE TABLE recovery (
            id INTEGER PRIMARY KEY CHECK(id = 1),
            session_id TEXT REFERENCES sessions(id) DEFERRABLE INITIALLY DEFERRED,
            segment_id TEXT REFERENCES segments(id) DEFERRABLE INITIALLY DEFERRED,
            last_confirmed_at REAL NOT NULL,
            clean_exit INTEGER NOT NULL CHECK(clean_exit IN (0, 1)),
            run_id TEXT NOT NULL,
            pending_start REAL,
            pending_end REAL,
            reason TEXT,
            CHECK(segment_id IS NULL OR session_id IS NOT NULL),
            CHECK((pending_start IS NULL AND pending_end IS NULL) OR
                  (pending_start IS NOT NULL AND pending_end IS NOT NULL AND
                   pending_start <= pending_end AND segment_id IS NULL))
        ) STRICT
        """,
        "CREATE UNIQUE INDEX one_active_session ON sessions ((1)) WHERE status IN ('running', 'paused')",
        "CREATE UNIQUE INDEX one_open_segment ON segments ((1)) WHERE ended_at IS NULL",
        "CREATE INDEX segments_by_session ON segments (session_id, position)"
    ]
}
