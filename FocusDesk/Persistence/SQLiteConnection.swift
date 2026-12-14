/**
 * [INPUT]: L10n、依赖系统 SQLite3 的连接、参数绑定和显式事务。
 * [OUTPUT]: 提供固定 SQL 执行、严格行解码与提交失败回滚。
 * [POS]: SQLiteSessionStore 私有连接；不拼接用户正文或泄露 SQL 错误内容。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import SQLite3

enum SQLiteValue {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)

    static func uuid(_ value: UUID?) -> Self { value.map { .text($0.uuidString) } ?? .null }
    static func date(_ value: Date?) -> Self { value.map { .real($0.timeIntervalSinceReferenceDate) } ?? .null }
    static func bool(_ value: Bool) -> Self { .integer(value ? 1 : 0) }
    static func optionalText(_ value: String?) -> Self { value.map(Self.text) ?? .null }
}

struct SQLiteFailure: LocalizedError {
    let code: Int32
    var errorDescription: String? { L10n.text("SQLite 错误代码：\(code)。", "SQLite error \(code).") }
}

struct SQLiteRow {
    let values: [SQLiteValue]

    func text(_ index: Int) throws -> String {
        guard case .text(let value) = try value(index) else { throw invalidField() }
        return value
    }

    func optionalText(_ index: Int) throws -> String? {
        if case .null = try value(index) { return nil }
        return try text(index)
    }

    func integer(_ index: Int) throws -> Int64 {
        guard case .integer(let value) = try value(index) else { throw invalidField() }
        return value
    }

    func bool(_ index: Int) throws -> Bool {
        let value = try integer(index)
        guard value == 0 || value == 1 else { throw invalidField() }
        return value == 1
    }

    func uuid(_ index: Int) throws -> UUID {
        let raw = try text(index)
        guard let value = UUID(uuidString: raw), value.uuidString.lowercased() == raw.lowercased() else {
            throw FocusDeskError.persistence(L10n.text("数据库包含无效 UUID。原有数据已保留。", "Invalid database UUID. Your data is intact."))
        }
        return value
    }

    func optionalUUID(_ index: Int) throws -> UUID? {
        if case .null = try value(index) { return nil }
        return try uuid(index)
    }

    func date(_ index: Int) throws -> Date {
        let interval: Double
        switch try value(index) {
        case .real(let value): interval = value
        case .integer(let value): interval = Double(value)
        default: throw invalidField()
        }
        guard interval.isFinite else { throw invalidField() }
        return Date(timeIntervalSinceReferenceDate: interval)
    }

    func optionalDate(_ index: Int) throws -> Date? {
        if case .null = try value(index) { return nil }
        return try date(index)
    }

    private func value(_ index: Int) throws -> SQLiteValue {
        guard values.indices.contains(index) else { throw invalidField() }
        return values[index]
    }

    private func invalidField() -> FocusDeskError {
        .persistence(L10n.text("数据库字段类型无效。原有数据已保留。", "Invalid database field type. Your data is intact."))
    }
}

final class SQLiteConnection {
    private let handle: OpaquePointer
    private static let busyTimeoutMilliseconds: Int32 = 5_000

    init(path: String) throws {
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            if let opened { sqlite3_close_v2(opened) }
            throw SQLiteFailure(code: result)
        }
        handle = opened
        sqlite3_extended_result_codes(handle, 1)
        sqlite3_busy_timeout(handle, Self.busyTimeoutMilliseconds)
    }

    deinit { sqlite3_close_v2(handle) }

    func execute(_ sql: String, _ bindings: [SQLiteValue] = []) throws {
        let statement = try prepare(sql, bindings)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
    }

    func query(_ sql: String, _ bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        let statement = try prepare(sql, bindings)
        defer { sqlite3_finalize(statement) }
        var result: [SQLiteRow] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                let values = try (0..<sqlite3_column_count(statement)).map { try readColumn(statement, $0) }
                result.append(SQLiteRow(values: values))
            case SQLITE_DONE: return result
            default: throw failure()
            }
        }
    }

    func integer(_ sql: String) throws -> Int64 {
        let rows = try query(sql)
        guard rows.count == 1, rows[0].values.count == 1 else { throw SQLiteFailure(code: SQLITE_CORRUPT) }
        return try rows[0].integer(0)
    }

    /// 将 WAL 日志合并回主库并截断；仅在正常退出或显式整理时调用。
    func checkpointWAL() throws {
        _ = try query("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    func transaction<Value>(immediate: Bool, _ body: () throws -> Value) throws -> Value {
        try execute(immediate ? "BEGIN IMMEDIATE" : "BEGIN DEFERRED")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            let original = error
            if sqlite3_get_autocommit(handle) == 0 {
                do { try execute("ROLLBACK") }
                catch { throw FocusDeskError.persistence(L10n.text("数据库回滚失败。请重新打开应用，原有文件已保留。", "Rollback failed. Reopen FocusDesk. The original file is intact.")) }
            }
            throw original
        }
    }

    // MARK: - 参数与字段边界

    private func prepare(_ sql: String, _ bindings: [SQLiteValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw failure()
        }
        do {
            guard sqlite3_bind_parameter_count(statement) == bindings.count else {
                throw SQLiteFailure(code: SQLITE_MISUSE)
            }
            for (offset, binding) in bindings.enumerated() {
                let index = Int32(offset + 1)
                let result: Int32
                switch binding {
                case .null: result = sqlite3_bind_null(statement, index)
                case .integer(let value): result = sqlite3_bind_int64(statement, index, value)
                case .real(let value): result = sqlite3_bind_double(statement, index, value)
                case .text(let value):
                    guard value.utf8.count < Int(Int32.max) else { throw SQLiteFailure(code: SQLITE_TOOBIG) }
                    result = value.utf8CString.withUnsafeBufferPointer { bytes in
                        sqlite3_bind_text(statement, index, bytes.baseAddress, Int32(bytes.count - 1),
                                          unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    }
                }
                guard result == SQLITE_OK else { throw failure() }
            }
            return statement
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
    }

    private func readColumn(_ statement: OpaquePointer, _ index: Int32) throws -> SQLiteValue {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_NULL: return .null
        case SQLITE_INTEGER: return .integer(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT: return .real(sqlite3_column_double(statement, index))
        case SQLITE_TEXT:
            guard let bytes = sqlite3_column_text(statement, index) else { throw failure() }
            let buffer = UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, index)))
            guard let text = String(bytes: buffer, encoding: .utf8) else {
                throw SQLiteFailure(code: SQLITE_CORRUPT)
            }
            return .text(text)
        default: throw SQLiteFailure(code: SQLITE_CORRUPT)
        }
    }

    private func failure() -> SQLiteFailure { SQLiteFailure(code: sqlite3_extended_errcode(handle)) }
}
