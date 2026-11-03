/**
 * [INPUT]: 依赖系统 SQLite3 C API 与独立临时数据库。
 * [OUTPUT]: 提供故障触发器写入和只读 SQL 证据查询。
 * [POS]: 绕开应用连接制造真实故障；不代替业务存储实现。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import SQLite3

enum SQLiteTestAccess {
    static func execute(_ sql: String, at url: URL, create: Bool = false) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX | (create ? SQLITE_OPEN_CREATE : 0)
        try withConnection(at: url, flags: flags) { database in
            var message: UnsafeMutablePointer<CChar>?
            let result = sqlite3_exec(database, sql, nil, nil, &message)
            defer { sqlite3_free(message) }
            guard result == SQLITE_OK else {
                throw failure(result, database: database, message: message.map { String(cString: $0) })
            }
        }
    }

    static func strings(_ sql: String, at url: URL) throws -> [String] {
        try withConnection(at: url, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX) { database in
            var statement: OpaquePointer?
            let prepared = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
            guard prepared == SQLITE_OK, let statement else { throw failure(prepared, database: database) }
            defer { sqlite3_finalize(statement) }
            var values: [String] = []
            while true {
                let result = sqlite3_step(statement)
                if result == SQLITE_DONE { return values }
                guard result == SQLITE_ROW else { throw failure(result, database: database) }
                if let text = sqlite3_column_text(statement, 0) { values.append(String(cString: text)) }
            }
        }
    }

    static func installSessionAbort(at url: URL) throws {
        try execute("""
            CREATE TRIGGER focusdesk_test_abort_session
            AFTER INSERT ON sessions
            BEGIN
                SELECT RAISE(ABORT, 'FOCUSDESK_TEST_INJECTED_FAILURE');
            END;
            """, at: url)
    }

    static func removeSessionAbort(at url: URL) throws {
        try execute("DROP TRIGGER focusdesk_test_abort_session;", at: url)
    }

    private static func withConnection<Value>(
        at url: URL, flags: Int32, operation: (OpaquePointer) throws -> Value
    ) throws -> Value {
        var connection: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &connection, flags, nil)
        guard result == SQLITE_OK, let connection else {
            let error = failure(result, database: connection)
            if let connection { sqlite3_close(connection) }
            throw error
        }
        defer { sqlite3_close(connection) }
        sqlite3_busy_timeout(connection, 3_000)
        return try operation(connection)
    }

    private static func failure(_ code: Int32, database: OpaquePointer?, message: String? = nil) -> NSError {
        let detail = message ?? database.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开测试数据库"
        return NSError(domain: "FocusDeskTests.SQLite", code: Int(code), userInfo: [NSLocalizedDescriptionKey: detail])
    }
}
