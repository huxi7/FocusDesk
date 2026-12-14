/**
 * [INPUT]: 依赖 L10n、SQLite V5 六表结构、计划与提醒账本 JSON 存储和快照校验。
 * [OUTPUT]: 提供 V5 快照、带基线检查的差量提交、计时检查点。
 * [POS]: 事务内核对工作区基线。提交成功才更新已保存快照。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import OSLog

@MainActor
final class SQLiteSessionStore: TimerCheckpointStore {
    private static let logger = Logger(subsystem: AppIdentity.subsystem, category: "Persistence")
    private let connection: SQLiteConnection
    private var committedSnapshot: WorkspaceSnapshot?
    private var committedDataVersion: Int64?

    init(url: URL? = nil, inMemory: Bool = false) throws {
        do {
            let path: String
            if inMemory { path = ":memory:" }
            else {
                let location = try url ?? AppPaths.storeURL()
                guard location.isFileURL else { throw FocusDeskError.invalid(L10n.text("数据库位置必须是本地文件。", "The database must be a local file.")) }
                try AppPaths.createDirectory(location.deletingLastPathComponent())
                path = location.path
            }
            connection = try SQLiteConnection(path: path)
            try SQLiteSchema.prepare(connection, inMemory: inMemory) { _ = try readSnapshot() }
            let initial = try connection.transaction(immediate: true) {
                let stored = try readSnapshot()
                let snapshot = stored ?? WorkspaceSnapshot.empty()
                if stored == nil { try writeWorkspace(snapshot) }
                return (snapshot, try connection.integer("PRAGMA data_version"))
            }
            committedSnapshot = initial.0
            committedDataVersion = initial.1
        } catch { throw Self.storageError(error, operation: L10n.text("无法打开本地数据库", "Couldn’t open the local database")) }
    }

    func load() throws -> WorkspaceSnapshot {
        do {
            let before = try connection.integer("PRAGMA data_version")
            let snapshot = try connection.transaction(immediate: false) {
                try SQLiteSchema.verifyIdentity(connection)
                guard let value = try readSnapshot() else {
                    throw FocusDeskError.persistence(L10n.text("数据库缺少工作区元数据。原有记录已保留。", "Workspace metadata is missing. Your records are intact."))
                }
                return value
            }
            let after = try connection.integer("PRAGMA data_version")
            // 读取期间有外部提交时，保留本次读取的基线，下一次写入核对内容。
            committedSnapshot = snapshot
            committedDataVersion = before == after ? after : nil
            return snapshot
        } catch { throw Self.storageError(error, operation: L10n.text("无法读取本地数据库", "Couldn’t read the local database")) }
    }

    func save(_ snapshot: WorkspaceSnapshot) throws {
        try SnapshotValidator.validate(snapshot, now: SnapshotValidator.evidenceDate(snapshot, now: snapshot.exportedAt))
        try write { previous in
            try writeChanges(from: previous, to: snapshot)
            return snapshot
        }
    }

    func save(_ snapshot: WorkspaceSnapshot, replacing expected: WorkspaceSnapshot) throws {
        guard committedSnapshot == expected else { throw FocusDeskError.workspaceChanged }
        try save(snapshot)
    }

    private func write(_ changes: (WorkspaceSnapshot) throws -> WorkspaceSnapshot) throws {
        do {
            let committed = try connection.transaction(immediate: true) {
                try SQLiteSchema.verifyIdentity(connection)
                let dataVersion = try connection.integer("PRAGMA data_version")
                guard let previous = committedSnapshot else { throw FocusDeskError.workspaceChanged }
                // 仅索引或触发器变化时可以继续。业务内容变化时拒绝旧快照。
                if dataVersion != committedDataVersion {
                    guard try readSnapshot() == previous else { throw FocusDeskError.workspaceChanged }
                }
                return (try changes(previous), dataVersion)
            }
            committedSnapshot = committed.0
            committedDataVersion = committed.1
        } catch { throw Self.storageError(error, operation: L10n.text("无法写入本地数据库", "Couldn’t write to the local database")) }
    }

    func advance(_ checkpoint: TimerCheckpoint) throws {
        try write { snapshot in
            let next = try checkpoint.advancing(snapshot)
            let previous = checkpoint.previous
            try connection.execute("""
                UPDATE recovery SET last_confirmed_at = ?
                WHERE id = 1 AND session_id = ? COLLATE NOCASE AND segment_id = ? COLLATE NOCASE
                    AND run_id = ? COLLATE NOCASE AND last_confirmed_at = ?
                    AND clean_exit = 0 AND pending_start IS NULL
                """, [.date(checkpoint.date), .uuid(previous.sessionID), .uuid(previous.segmentID),
                      .uuid(previous.runID), .date(previous.lastConfirmedAt)])
            guard try connection.integer("SELECT changes()") == 1 else { throw FocusDeskError.workspaceChanged }
            try connection.execute("UPDATE workspace SET exported_at = ? WHERE id = 1 AND exported_at = ?",
                                   [.date(checkpoint.date), .date(snapshot.exportedAt)])
            guard try connection.integer("SELECT changes()") == 1 else { throw FocusDeskError.workspaceChanged }
            return next
        }
    }

    /// 正常退出前尽力合并并截断 WAL，保持主库紧凑；失败不影响已提交数据。
    func checkpointWAL() {
        do { try connection.checkpointWAL() }
        catch { _ = Self.storageError(error, operation: L10n.text("WAL 合并未完成", "WAL checkpoint incomplete")) }
    }

    // MARK: - 一致性值快照

    private func readSnapshot() throws -> WorkspaceSnapshot? {
        let workspace = try connection.query("SELECT id, schema_version, exported_at, time_zone_identifier, daily_goal, day_start_hour, reminder_preferences, next_first_task, arrivals, reminder_ledger, ritual_state, hidden_recent_sessions FROM workspace")
        let categories = try connection.query("SELECT id, name, color_token, created_at, updated_at, is_archived FROM categories ORDER BY position")
        let sessions = try connection.query("SELECT id, title, category_id, note, status, created_at, ended_at, updated_at, source, is_edited FROM sessions ORDER BY position")
        let segments = try connection.query("SELECT id, session_id, started_at, ended_at, source, is_edited FROM segments ORDER BY position")
        let countdowns = try SQLitePlanStorage.readCountdowns(connection)
        let recovery = try connection.query("SELECT id, session_id, segment_id, last_confirmed_at, clean_exit, run_id, pending_start, pending_end, reason FROM recovery")
        guard workspace.count <= 1, recovery.count <= 1 else {
            throw FocusDeskError.persistence(L10n.text("数据库含重复工作区或恢复依据。", "Duplicate workspace or recovery data."))
        }
        guard let metadata = workspace.first else {
            guard categories.isEmpty, sessions.isEmpty, segments.isEmpty, recovery.isEmpty, countdowns.isEmpty else {
                throw FocusDeskError.persistence(L10n.text("数据库缺少工作区元数据。原有记录已保留。", "Workspace metadata is missing. Your records are intact."))
            }
            return nil
        }
        guard try metadata.integer(0) == 1 else { throw FocusDeskError.persistence(L10n.text("工作区标识无效。", "Invalid workspace ID.")) }
        let categoryRecords = try categories.map { row in
            CategoryRecord(id: try row.uuid(0), name: try row.text(1), createdAt: try row.date(3),
                           updatedAt: try row.date(4), isArchived: try row.bool(5),
                           colorToken: try row.optionalText(2))
        }
        let segmentRecords = try segments.map { row in
            guard let source = RecordSource(rawValue: try row.text(4)) else {
                throw FocusDeskError.persistence(L10n.text("数据库片段来源无效。", "Invalid interval source."))
            }
            return SegmentRecord(id: try row.uuid(0), sessionID: try row.uuid(1), startedAt: try row.date(2),
                                 endedAt: try row.optionalDate(3), source: source, isEdited: try row.bool(5))
        }
        let grouped = Dictionary(grouping: segmentRecords, by: \.sessionID)
        let sessionRecords = try sessions.map { row in
            guard let status = SessionStatus(rawValue: try row.text(4)),
                  let source = RecordSource(rawValue: try row.text(8)) else {
                throw FocusDeskError.persistence(L10n.text("数据库记录状态或来源无效。", "Invalid record status or source."))
            }
            let id = try row.uuid(0)
            return SessionRecord(id: id, title: try row.text(1), categoryID: try row.optionalUUID(2),
                                 note: try row.text(3), status: status, createdAt: try row.date(5),
                                 endedAt: try row.optionalDate(6), updatedAt: try row.date(7),
                                 source: source, isEdited: try row.bool(9), segments: grouped[id] ?? [])
        }
        let sessionIDs = Set(sessionRecords.map(\.id))
        guard segmentRecords.allSatisfy({ sessionIDs.contains($0.sessionID) }) else {
            throw FocusDeskError.persistence(L10n.text("数据库包含无所属记录的片段。", "An interval has no matching record."))
        }
        let checkpoint = try recovery.first.map { row in
            guard try row.integer(0) == 1 else { throw FocusDeskError.persistence(L10n.text("恢复依据标识无效。", "Invalid recovery ID.")) }
            return RecoveryRecord(sessionID: try row.optionalUUID(1), segmentID: try row.optionalUUID(2),
                                  lastConfirmedAt: try row.date(3), cleanExit: try row.bool(4), runID: try row.uuid(5),
                                  pendingStart: try row.optionalDate(6), pendingEnd: try row.optionalDate(7),
                                  reason: try row.optionalText(8))
        }
        let snapshot = WorkspaceSnapshot(schemaVersion: Int(try metadata.integer(1)), exportedAt: try metadata.date(2),
                                         timeZoneIdentifier: try metadata.text(3), dayStartHour: Int(try metadata.integer(5)),
                                         categories: categoryRecords,
                                         sessions: sessionRecords,
                                         hiddenRecentSessionIDs: try SQLitePlanStorage.decode(Set<UUID>.self, from: metadata.text(11)),
                                         recovery: checkpoint,
                                         dailyGoal: try SQLitePlanStorage.decodeGoal(metadata.optionalText(4)), countdowns: countdowns,
                                         reminderPreferences: try SQLitePlanStorage.decode(ReminderPreferences.self, from: metadata.text(6)),
                                         arrivals: try SQLitePlanStorage.decode([ArrivalRecord].self, from: metadata.text(8)),
                                         reminderLedger: try SQLitePlanStorage.decode([ReminderDayLedger].self, from: metadata.text(9)),
                                         ritualState: try SQLitePlanStorage.decode(RitualState.self, from: metadata.text(10)))
        let evidence = SnapshotValidator.evidenceDate(snapshot, now: max(Date(), snapshot.exportedAt))
        try SnapshotValidator.validate(snapshot, now: evidence)
        return snapshot
    }

    // MARK: - 仅写入变化的行

    private func writeChanges(from old: WorkspaceSnapshot?, to new: WorkspaceSnapshot) throws {
        let oldCategories = old?.categories ?? []
        let oldSessions = old?.sessions ?? []
        let oldSegments = oldSessions.flatMap(\.segments)
        let newSegments = new.sessions.flatMap(\.segments)

        try deleteRemoved(oldSegments, retaining: newSegments, sql: "DELETE FROM segments WHERE id = ?")
        try deleteRemoved(oldSessions, retaining: new.sessions, sql: "DELETE FROM sessions WHERE id = ?")
        try deleteRemoved(oldCategories, retaining: new.categories, sql: "DELETE FROM categories WHERE id = ?")
        for change in changed(oldCategories, new.categories) { try writeCategory(change.element, position: change.offset) }

        let sessions = changed(oldSessions, new.sessions)
        for change in sessions where change.element.status == .ended { try writeSession(change.element, position: change.offset) }
        for change in sessions where change.element.status != .ended { try writeSession(change.element, position: change.offset) }
        let segments = changed(oldSegments, newSegments)
        for change in segments where change.element.endedAt != nil { try writeSegment(change.element, position: change.offset) }
        for change in segments where change.element.endedAt == nil { try writeSegment(change.element, position: change.offset) }

        try SQLitePlanStorage.writeChanges(from: old, to: new, connection: connection)
        if old?.schemaVersion != new.schemaVersion || old?.exportedAt != new.exportedAt ||
            old?.timeZoneIdentifier != new.timeZoneIdentifier || old?.dayStartHour != new.dayStartHour { try writeWorkspace(new) }
        if old?.recovery != new.recovery {
            if let recovery = new.recovery { try writeRecovery(recovery) }
            else { try connection.execute("DELETE FROM recovery WHERE id = 1") }
        }
    }

    private func changed<Record: Identifiable & Equatable>(_ old: [Record], _ new: [Record]) -> [(offset: Int, element: Record)] where Record.ID == UUID {
        let indexed = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($0.element.id, $0) })
        return new.enumerated().filter { value in
            guard let previous = indexed[value.element.id] else { return true }
            return previous.offset != value.offset || previous.element != value.element
        }
    }

    private func deleteRemoved<Record: Identifiable>(_ old: [Record], retaining new: [Record], sql: String) throws where Record.ID == UUID {
        let retained = Set(new.map(\.id))
        for record in old where !retained.contains(record.id) { try connection.execute(sql, [.uuid(record.id)]) }
    }

    private func writeCategory(_ record: CategoryRecord, position: Int) throws {
        try connection.execute("""
            INSERT INTO categories (id, name, color_token, created_at, updated_at, is_archived, position) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET name = excluded.name, color_token = excluded.color_token,
                created_at = excluded.created_at, updated_at = excluded.updated_at,
                is_archived = excluded.is_archived, position = excluded.position
            """, [.uuid(record.id), .text(record.name), .optionalText(record.colorToken), .date(record.createdAt),
                    .date(record.updatedAt), .bool(record.isArchived), .integer(Int64(position))])
    }

    private func writeSession(_ record: SessionRecord, position: Int) throws {
        try connection.execute("""
            INSERT INTO sessions (id, title, category_id, note, status, created_at, ended_at, updated_at, source, is_edited, position)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET title = excluded.title, category_id = excluded.category_id, note = excluded.note,
                status = excluded.status, created_at = excluded.created_at, ended_at = excluded.ended_at,
                updated_at = excluded.updated_at, source = excluded.source, is_edited = excluded.is_edited, position = excluded.position
            """, [.uuid(record.id), .text(record.title), .uuid(record.categoryID), .text(record.note), .text(record.status.rawValue),
                    .date(record.createdAt), .date(record.endedAt), .date(record.updatedAt), .text(record.source.rawValue),
                    .bool(record.isEdited), .integer(Int64(position))])
    }

    private func writeSegment(_ record: SegmentRecord, position: Int) throws {
        try connection.execute("""
            INSERT INTO segments (id, session_id, started_at, ended_at, source, is_edited, position) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET session_id = excluded.session_id, started_at = excluded.started_at,
                ended_at = excluded.ended_at, source = excluded.source, is_edited = excluded.is_edited, position = excluded.position
            """, [.uuid(record.id), .uuid(record.sessionID), .date(record.startedAt), .date(record.endedAt),
                    .text(record.source.rawValue), .bool(record.isEdited), .integer(Int64(position))])
    }

    private func writeWorkspace(_ snapshot: WorkspaceSnapshot) throws {
        try connection.execute("""
            INSERT INTO workspace (id, schema_version, exported_at, time_zone_identifier, day_start_hour) VALUES (1, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET schema_version = excluded.schema_version,
                exported_at = excluded.exported_at, time_zone_identifier = excluded.time_zone_identifier,
                day_start_hour = excluded.day_start_hour
            """, [.integer(Int64(snapshot.schemaVersion)), .date(snapshot.exportedAt), .text(snapshot.timeZoneIdentifier),
                    .integer(Int64(snapshot.dayStartHour))])
    }

    private func writeRecovery(_ record: RecoveryRecord) throws {
        try connection.execute("""
            INSERT INTO recovery (id, session_id, segment_id, last_confirmed_at, clean_exit, run_id, pending_start, pending_end, reason)
            VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET session_id = excluded.session_id, segment_id = excluded.segment_id,
                last_confirmed_at = excluded.last_confirmed_at, clean_exit = excluded.clean_exit, run_id = excluded.run_id,
                pending_start = excluded.pending_start, pending_end = excluded.pending_end, reason = excluded.reason
            """, [.uuid(record.sessionID), .uuid(record.segmentID), .date(record.lastConfirmedAt), .bool(record.cleanExit),
                    .uuid(record.runID), .date(record.pendingStart), .date(record.pendingEnd), .optionalText(record.reason)])
    }

    private static func storageError(_ error: Error, operation: String) -> FocusDeskError {
        let detail = error as NSError
        let code = (error as? SQLiteFailure).map { Int($0.code) } ?? detail.code
        logger.error("本地存储失败，错误域：\(detail.domain, privacy: .public)，代码：\(code, privacy: .public)")
        if let known = error as? FocusDeskError { return known }
        return .persistence(L10n.text("\(operation)。原有数据已保留。错误代码：\(code)。", "\(operation). Your data is intact. Error \(code)."))
    }
}
