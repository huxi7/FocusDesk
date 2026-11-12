/**
 * [INPUT]: 依赖提醒账本、统一保存入口、临时 SQLite、JSON 和失败存储。
 * [OUTPUT]: 验证账本上下文、额度、往返、原子回滚、旧 V4 补列和到达合并。
 * [POS]: 重启状态的存储验收；历史引用独立于当前记录，只使用临时数据库和备份。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("提醒账本存储", .serialized)
@MainActor
struct ReminderLedgerTests {
    @Test("全部账本字段在 SQLite 精确重开、JSON、导出和恢复后相同")
    func fullLedgerRoundTrip() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = testDate("2026-11-02T12:00:00Z").addingTimeInterval(0.125)
        var snapshot = validSnapshot(now: now)
        snapshot.reminderLedger = [sample(now: now)]
        let url = directory.appendingPathComponent("Workspace.sqlite")
        try SQLiteSessionStore(url: url).save(snapshot)
        #expect(try SQLiteSessionStore(url: url).load() == snapshot)
        #expect(try SnapshotCodec.decode(SnapshotCodec.encode(snapshot), now: now) == snapshot)
        let backup = try BackupService(directory: directory.appendingPathComponent("Backups"))
        let export = directory.appendingPathComponent("export.json")
        try await backup.export(snapshot, to: export, now: now)
        #expect(try await backup.read(from: export, now: now) == snapshot)
        let rig = try TestRig(now: now)
        try rig.controller.replace(with: snapshot)
        #expect(rig.controller.snapshot.reminderLedger == snapshot.reminderLedger)
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["5"])
    }

    @Test("V1–V4 缺失 JSON 账本按空数组解码", arguments: [1, 2, 3, 4])
    func missingJSONLedgerDefaults(_ version: Int) throws {
        let snapshot = validSnapshot()
        var object = try #require(JSONSerialization.jsonObject(with: SnapshotCodec.encode(snapshot)) as? [String: Any])
        object["schemaVersion"] = version
        object.removeValue(forKey: "reminderLedger")
        if version < 3 { object.removeValue(forKey: "dayStartHour") }
        if version == 1 { object.removeValue(forKey: "countdowns") }
        #expect(try SnapshotCodec.decode(JSONSerialization.data(withJSONObject: object), now: snapshot.exportedAt) == snapshot)
    }

    @Test("中间 V4 数据库缺少账本列时原子补空列，失败回滚")
    func intermediateV4AddsLedgerAtomically() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let before = validSnapshot()
        try SQLiteSessionStore(url: url).save(before)
        try SQLiteTestAccess.execute("ALTER TABLE workspace DROP COLUMN reminder_ledger; UPDATE workspace SET time_zone_identifier = 'Unknown/NoCity'", at: url)
        #expect(throws: FocusDeskError.self) { _ = try SQLiteSessionStore(url: url) }
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM pragma_table_info('workspace') WHERE name = 'reminder_ledger'", at: url) == ["0"])
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version", at: url) == ["5"])
        try SQLiteTestAccess.execute("UPDATE workspace SET time_zone_identifier = 'Asia/Shanghai'", at: url)
        #expect(try SQLiteSessionStore(url: url).load() == before)
        #expect(try SQLiteTestAccess.strings("SELECT reminder_ledger FROM workspace", at: url) == ["[]"])
    }

    @Test("账本失败回滚同事务到达、偏好和片段，重试提交全部字段")
    func ledgerFailureRollsBackAllRows() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let before = validSnapshot()
        let store = try SQLiteSessionStore(url: url)
        try store.save(before)
        var next = before
        next.reminderLedger = [sample(now: before.exportedAt)]
        next.arrivals = [ArrivalRecord(day: DayBoundary(next).day(containing: next.exportedAt), arrivedAt: next.exportedAt)]
        next.reminderPreferences.showsTitle = false
        next.sessions[0].note = "与账本一起保存"
        try SQLiteTestAccess.execute("CREATE TRIGGER abort_ledger BEFORE UPDATE OF reminder_ledger ON workspace BEGIN SELECT RAISE(ABORT, 'test'); END", at: url)
        #expect(throws: FocusDeskError.self) { try store.save(next) }
        #expect(try SQLiteSessionStore(url: url).load() == before)
        try SQLiteTestAccess.execute("DROP TRIGGER abort_ledger", at: url)
        try store.save(next)
        #expect(try SQLiteSessionStore(url: url).load() == next)
    }

    @Test("纯账本只写检查点，合并到达刷新备份，无变化跳过")
    func ledgerCommitKindsAndArrivalMerge() throws {
        let rig = try TestRig(now: testDate("2026-11-02T12:00:00Z"))
        let backup = LedgerBackupSpy()
        rig.controller.backupService = backup
        let ledger = [sample(now: rig.controller.now)]
        try rig.controller.saveReminderLedger(ledger)
        #expect(rig.controller.snapshot.reminderLedger == ledger)
        #expect(backup.scheduled.isEmpty)
        let saves = rig.store.successfulSaves
        try rig.controller.saveReminderLedger(ledger)
        #expect(rig.store.successfulSaves == saves)
        // 传入旧口径日期，保存入口按真实时刻重新归日。
        let first = ArrivalRecord(day: CalendarDay(year: 2000, month: 1, day: 1), arrivedAt: rig.controller.now.addingTimeInterval(-600))
        try rig.controller.saveReminderLedger(ledger, arrivals: [first])
        #expect(backup.scheduled.count == 1)
        let savedArrival = try #require(rig.controller.snapshot.arrivals.first)
        #expect(savedArrival.day == DayBoundary(rig.controller.snapshot).day(containing: first.arrivedAt))
        #expect(savedArrival.arrivedAt == first.arrivedAt)
        let currentSaves = rig.store.successfulSaves
        try rig.controller.saveReminderLedger(ledger, arrivals: [first])
        #expect(rig.store.successfulSaves == currentSaves)
        let earlier = ArrivalRecord(day: first.day, arrivedAt: first.arrivedAt.addingTimeInterval(-600))
        try rig.controller.saveReminderLedger(ledger, arrivals: [first, earlier])
        #expect(rig.controller.snapshot.arrivals.first?.arrivedAt == earlier.arrivedAt)
        #expect(backup.scheduled.count == 2)
        try rig.controller.saveDayStartHour(6)
        #expect(rig.controller.snapshot.reminderLedger == ledger)
        try rig.controller.start(title: "后续工作", categoryID: nil)
        #expect(rig.controller.snapshot.reminderLedger == ledger)
    }

    @Test("到达与账本统一保存失败不发布，非法时刻不污染当前快照", arguments: ["save", "future", "nan"])
    func unifiedCommitFailure(_ condition: String) throws {
        let rig = try TestRig()
        let before = rig.controller.snapshot
        let instant: Date
        switch condition {
        case "future": instant = rig.controller.now.addingTimeInterval(1)
        case "nan": instant = Date(timeIntervalSinceReferenceDate: .nan)
        default: instant = rig.controller.now; rig.store.failSaves = true
        }
        let arrival = ArrivalRecord(day: CalendarDay(year: 2000, month: 1, day: 1), arrivedAt: instant)
        #expect(throws: FocusDeskError.self) {
            try rig.controller.saveReminderLedger([sample(now: rig.controller.now)], arrivals: [arrival])
        }
        #expect(rig.controller.snapshot == before && rig.store.snapshot == before)
    }

    @Test("账本范围、额度、标识和上下文拒绝坏输入", arguments: [
        "day", "duplicateDay", "notifications", "panels", "notificationID", "panelID", "executed", "ignored",
        "snoozeNegative", "snoozeNan", "snoozeInfinity", "contextNan", "pauseNan", "secondsNegative", "secondsInfinity",
        "promotionNegative", "promotionAfterConfirmed", "activeWrap", "wrapKind", "roundID", "pauseOwner", "startOwner", "wrapOwner",
        "paceZone", "paceHour", "paceEnd", "paceBoundary", "paceAttention", "paceCritical", "paceEqual", "paceNan", "paceCategories"
    ])
    func invalidLedger(_ condition: String) throws {
        var snapshot = validSnapshot()
        var entry = sample(now: snapshot.exportedAt)
        switch condition {
        case "day": entry.day = CalendarDay(year: 2026, month: 2, day: 30)
        case "notifications": entry.notificationIDs = (0..<9).map { _ in UUID() }
        case "panels": entry.panelIDs = (0..<4).map { _ in UUID() }
        case "notificationID": entry.notificationIDs.append(entry.notificationIDs[0])
        case "panelID": entry.panelIDs.append(entry.panelIDs[0])
        case "executed": entry.executedRounds = -1
        case "ignored": entry.ignoredRounds = -1
        case "snoozeNegative": entry.snoozedPresenceSeconds = -1
        case "snoozeNan": entry.snoozedPresenceSeconds = .nan
        case "snoozeInfinity": entry.snoozedPresenceSeconds = .infinity
        case "contextNan": entry.activeRound?.contextAt = Date(timeIntervalSinceReferenceDate: .nan)
        case "pauseNan": entry.ignoredPause?.pausedAt = Date(timeIntervalSinceReferenceDate: .nan)
        case "secondsNegative": entry.activeRound?.confirmedPresenceSeconds = -1
        case "secondsInfinity": entry.activeRound?.confirmedPresenceSeconds = .infinity
        case "promotionNegative": entry.activeRound?.promotedPresenceSeconds = -1
        case "promotionAfterConfirmed": entry.activeRound?.promotedPresenceSeconds = 1000
        case "activeWrap": entry.activeRound?.kind = .wrapUp
        case "wrapKind": entry.wrapUpRound?.kind = .pause
        case "roundID": entry.wrapUpRound?.id = entry.activeRound!.id
        case "pauseOwner": entry.activeRound?.sessionID = nil
        case "startOwner": entry.activeRound?.kind = .start
        case "wrapOwner": entry.wrapUpRound?.sessionID = UUID()
        case "paceZone": entry.automaticPace?.timeZoneIdentifier = "Unknown/NoCity"
        case "paceHour": entry.automaticPace?.dayStartHour = 7
        case "paceEnd": entry.automaticPace?.endOfDayMinutes = 1440
        case "paceBoundary": entry.automaticPace?.endOfDayMinutes = 240
        case "paceAttention": entry.automaticPace?.attention = -0.1
        case "paceCritical": entry.automaticPace?.critical = 1.1
        case "paceEqual": entry.automaticPace?.critical = 0.35
        case "paceNan": entry.automaticPace?.attention = .nan
        case "paceCategories": entry.automaticPace?.categoryIDs = []
        default: break
        }
        snapshot.reminderLedger = condition == "duplicateDay" ? [entry, entry] : [entry]
        #expect(throws: FocusDeskError.self) { try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt) }
    }

    @Test("合法额度端点和缺失历史会话、分类引用仍可保存")
    func historicalIdentifiersAndBounds() throws {
        var snapshot = validSnapshot()
        var entry = sample(now: snapshot.exportedAt)
        entry.notificationIDs = (0..<8).map { _ in UUID() }
        entry.panelIDs = (0..<3).map { _ in UUID() }
        entry.executedRounds = 0
        entry.ignoredRounds = 0
        entry.snoozedPresenceSeconds = 0
        entry.activeRound?.confirmedPresenceSeconds = 0
        entry.activeRound?.promotedPresenceSeconds = 0
        entry.automaticPace?.attention = 0
        entry.automaticPace?.critical = 1
        snapshot.reminderLedger = [entry]
        snapshot.sessions = []
        snapshot.categories = []
        try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt)
        #expect(try SnapshotCodec.decode(SnapshotCodec.encode(snapshot), now: snapshot.exportedAt) == snapshot)
    }

    private func sample(now: Date) -> ReminderDayLedger {
        let id = UUID()
        var entry = ReminderDayLedger(day: CalendarDay(now, timeZone: TimeZone(secondsFromGMT: 0)!))
        entry.notificationIDs = [id]
        entry.panelIDs = [id]
        entry.executedRounds = 4
        entry.ignoredRounds = 2
        entry.startDismissed = true
        entry.hasFocused = true
        entry.wrapUpAttempted = true
        entry.ignoredPause = ReminderPauseIdentity(sessionID: UUID(), pausedAt: now.addingTimeInterval(-600))
        entry.activeRound = ReminderRoundLedger(id: id, kind: .pause, sessionID: UUID(), contextAt: now.addingTimeInterval(-120),
            level: .panel, confirmedPresenceSeconds: 120.125, promotedPresenceSeconds: 60.125,
            isImmediate: false, notificationAttempted: true, panelAttempted: true)
        entry.wrapUpRound = ReminderRoundLedger(id: UUID(), kind: .wrapUp, sessionID: nil, contextAt: now,
            level: .menuBar, confirmedPresenceSeconds: 0, promotedPresenceSeconds: nil,
            isImmediate: true, notificationAttempted: false, panelAttempted: false)
        entry.snoozedPresenceSeconds = 33.125
        entry.automaticPace = ReminderPaceLedger(timeZoneIdentifier: "UTC", dayStartHour: 4, endOfDayMinutes: 1410,
            categoryIDs: [UUID()], attention: 0.35, critical: 0.75, isFallback: false)
        return entry
    }
}

@MainActor
private final class LedgerBackupSpy: SnapshotBackup {
    var scheduled: [WorkspaceSnapshot] = []
    func schedule(_ snapshot: WorkspaceSnapshot, at date: Date) { scheduled.append(snapshot) }
}
