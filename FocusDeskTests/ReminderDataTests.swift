/**
 * [INPUT]: 依赖隔离快照、可控时钟、失败存储与提醒保存入口。
 * [OUTPUT]: 验证 V4 边界、旧备份默认值、到达归属、日界重归日、保存回滚与异步保护。
 * [POS]: 数据契约测试；恢复保留待确认时间，保护基线覆盖所有新增字段，磁盘仅用临时目录。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("V4 提醒数据")
@MainActor
struct ReminderDataTests {
    @Test("旧备份补默认值，小目标保底不超过目标", arguments: [1, 2, 3], [900.0, 3600, 21600])
    func legacyDefaults(version: Int, target: Double) throws {
        var snapshot = validSnapshot()
        snapshot.dailyGoal = DailyGoal(targetSeconds: target)
        var object = try #require(JSONSerialization.jsonObject(with: SnapshotCodec.encode(snapshot)) as? [String: Any])
        object["schemaVersion"] = version
        object.removeValue(forKey: "reminderPreferences")
        object.removeValue(forKey: "nextFirstTask")
        object.removeValue(forKey: "arrivals")
        if version < 3 { object.removeValue(forKey: "dayStartHour") }
        if version == 1 { object.removeValue(forKey: "countdowns") }
        var goal = try #require(object["dailyGoal"] as? [String: Any])
        goal.removeValue(forKey: "floorSeconds")
        goal.removeValue(forKey: "endOfDayMinutes")
        object["dailyGoal"] = goal
        let decoded = try SnapshotCodec.decode(JSONSerialization.data(withJSONObject: object), now: snapshot.exportedAt)
        #expect(decoded == snapshot)
        #expect(decoded.schemaVersion == WorkspaceSnapshot.currentVersion)
        #expect(decoded.dailyGoal?.floorSeconds == min(7200, target))
        #expect(decoded.endOfDayMinutes == 1410)
        #expect(decoded.reminderPreferences == ReminderPreferences())
        #expect(decoded.nextFirstTask == nil && decoded.arrivals.isEmpty)
    }

    @Test("新小目标默认保底兼容，显式非法保底不修剪")
    func newGoalDefaultsAndExplicitFloor() throws {
        var snapshot = validSnapshot()
        snapshot.dailyGoal = DailyGoal(targetSeconds: 900)
        #expect(snapshot.dailyGoal?.floorSeconds == 900)
        try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt)
        snapshot.dailyGoal = DailyGoal(targetSeconds: 900, floorSeconds: 7200)
        #expect(snapshot.dailyGoal?.floorSeconds == 7200)
        #expect(throws: FocusDeskError.self) { try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt) }
        #expect(throws: FocusDeskError.self) { _ = try SnapshotCodec.decode(SnapshotCodec.encode(snapshot), now: snapshot.exportedAt) }
    }

    @Test("提醒分钟与配速边界拒绝越界值", arguments: ["startLow", "startHigh", "pauseLow", "pauseHigh", "intervalLow", "intervalHigh", "leadLow", "leadHigh", "orangeZero", "equal", "reversed", "redHigh"])
    func invalidPreferences(_ condition: String) throws {
        var snapshot = validSnapshot()
        switch condition {
        case "startLow": snapshot.reminderPreferences.startReminderMinutes = 4
        case "startHigh": snapshot.reminderPreferences.startReminderMinutes = 121
        case "pauseLow": snapshot.reminderPreferences.pauseReminderMinutes = 0
        case "pauseHigh": snapshot.reminderPreferences.pauseReminderMinutes = 61
        case "intervalLow": snapshot.reminderPreferences.escalationMinutes = 0
        case "intervalHigh": snapshot.reminderPreferences.escalationMinutes = 31
        case "leadLow": snapshot.reminderPreferences.wrapUpLeadMinutes = -1
        case "leadHigh": snapshot.reminderPreferences.wrapUpLeadMinutes = 121
        case "orangeZero": snapshot.reminderPreferences.manualAttentionPercent = 0
        case "equal": snapshot.reminderPreferences.manualAttentionPercent = 60
        case "reversed": snapshot.reminderPreferences.manualAttentionPercent = 80
        default: snapshot.reminderPreferences.manualCriticalPercent = 101
        }
        // 关闭开关也不允许非法配置穿过保存或导入边界。
        snapshot.reminderPreferences.startReminderEnabled = false
        snapshot.reminderPreferences.paceColorEnabled = false
        #expect(throws: FocusDeskError.self) { try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt) }
    }

    @Test("提醒各范围端点合法", arguments: [false, true])
    func validPreferenceBounds(_ upper: Bool) throws {
        var snapshot = validSnapshot()
        snapshot.reminderPreferences.startReminderMinutes = upper ? 120 : 5
        snapshot.reminderPreferences.pauseReminderMinutes = upper ? 60 : 1
        snapshot.reminderPreferences.escalationMinutes = upper ? 30 : 1
        snapshot.reminderPreferences.wrapUpLeadMinutes = upper ? 120 : 0
        snapshot.reminderPreferences.manualAttentionPercent = upper ? 99 : 1
        snapshot.reminderPreferences.manualCriticalPercent = upper ? 100 : 2
        try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt)
    }

    @Test("停用目标仍校验保底与收工", arguments: ["floorLow", "floorHigh", "floorNan", "floorInfinity", "endLow", "endHigh", "endBoundary"])
    func invalidGoalFields(_ condition: String) throws {
        var snapshot = validSnapshot()
        snapshot.dailyGoal = DailyGoal(isEnabled: false)
        switch condition {
        case "floorLow": snapshot.dailyGoal?.floorSeconds = 899
        case "floorHigh": snapshot.dailyGoal?.floorSeconds = 21601
        case "floorNan": snapshot.dailyGoal?.floorSeconds = .nan
        case "floorInfinity": snapshot.dailyGoal?.floorSeconds = .infinity
        case "endLow": snapshot.dailyGoal?.endOfDayMinutes = -1
        case "endHigh": snapshot.dailyGoal?.endOfDayMinutes = 1440
        default: snapshot.dailyGoal?.endOfDayMinutes = snapshot.dayStartHour * 60
        }
        #expect(throws: FocusDeskError.self) { try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt) }
    }

    @Test("收工端点与跨午夜钟点合法", arguments: [0, 239, 241, 1439])
    func validEndOfDay(_ minutes: Int) throws {
        var snapshot = validSnapshot()
        snapshot.dailyGoal = DailyGoal(targetSeconds: 900, isEnabled: false, floorSeconds: 900, endOfDayMinutes: minutes)
        try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt)
    }

    @Test("到达日期、归属、顺序、重复和未来时刻校验", arguments: ["invalidDay", "wrongDay", "duplicate", "reverse", "future", "nan"])
    func invalidArrivals(_ condition: String) throws {
        var snapshot = validSnapshot()
        let today = DayBoundary(snapshot).day(containing: snapshot.exportedAt)
        let first = ArrivalRecord(day: today.adding(days: -1), arrivedAt: snapshot.exportedAt.addingTimeInterval(-86400))
        let second = ArrivalRecord(day: today, arrivedAt: snapshot.exportedAt)
        switch condition {
        case "invalidDay": snapshot.arrivals = [ArrivalRecord(day: CalendarDay(year: 2026, month: 2, day: 29), arrivedAt: snapshot.exportedAt)]
        case "wrongDay": snapshot.arrivals = [ArrivalRecord(day: today.adding(days: -1), arrivedAt: snapshot.exportedAt)]
        case "duplicate": snapshot.arrivals = [first, first]
        case "reverse": snapshot.arrivals = [second, first]
        case "future": snapshot.arrivals = [ArrivalRecord(day: today, arrivedAt: snapshot.exportedAt.addingTimeInterval(1))]
        default: snapshot.arrivals = [ArrivalRecord(day: today, arrivedAt: Date(timeIntervalSinceReferenceDate: .nan))]
        }
        #expect(throws: FocusDeskError.self) { try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt) }
    }

    @Test("首件事项的空白与无效日期被拒绝", arguments: [false, true])
    func invalidNextTask(_ invalidDay: Bool) throws {
        var snapshot = validSnapshot()
        snapshot.nextFirstTask = NextFirstTask(day: CalendarDay(year: 2026, month: 2, day: invalidDay ? 30 : 28),
                                              title: invalidDay ? "复习" : " \n\t ")
        #expect(throws: FocusDeskError.self) { try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt) }
    }

    @Test("四个保存接口与计时、计划交错提交，不覆盖已有到达")
    func saveEntrypoints() throws {
        let rig = try TestRig()
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        let today = DayBoundary(rig.controller.snapshot).day(containing: rig.controller.now)
        let arrival = ArrivalRecord(day: today, arrivedAt: rig.controller.now)
        try rig.controller.recordArrival(arrival)
        try rig.controller.start(title: "复习", categoryID: nil)
        rig.clock.advance(60)
        var preferences = rig.controller.snapshot.reminderPreferences
        preferences.startReminderMinutes = 45
        try rig.controller.savePreferences(preferences)
        try plan.saveGoal(DailyGoal(targetSeconds: 3600, endOfDayMinutes: 1380))
        try rig.controller.saveNextFirstTask("  继续复习\n", for: today.adding(days: 1))
        try rig.controller.checkpoint()
        let saves = rig.store.successfulSaves
        try rig.controller.recordArrival(ArrivalRecord(day: today, arrivedAt: rig.controller.now))
        #expect(rig.store.successfulSaves == saves)
        #expect(rig.controller.snapshot.arrivals == [arrival])
        #expect(rig.controller.snapshot.nextFirstTask?.title == "继续复习")
        #expect(rig.controller.snapshot.dailyGoal?.endOfDayMinutes == 1380)
        #expect(rig.controller.snapshot.reminderPreferences == preferences)
        #expect(rig.controller.currentSession?.status == .running)
        try rig.controller.clearNextFirstTask()
        #expect(rig.controller.snapshot.nextFirstTask == nil)
        try rig.controller.saveNextFirstTask("新事项", for: today)
        try rig.controller.saveNextFirstTask(" \n\t", for: today)
        #expect(rig.controller.snapshot.nextFirstTask == nil)
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    @Test("四个接口保存失败不发布，重试提交最新快照", arguments: ["preferences", "next", "clear", "arrival"])
    func failedSaves(_ operation: String) throws {
        let rig = try TestRig()
        let today = DayBoundary(rig.controller.snapshot).day(containing: rig.controller.now)
        try rig.controller.saveNextFirstTask("原事项", for: today)
        var preferences = ReminderPreferences()
        preferences.showsTitle = false
        func save() throws {
            switch operation {
            case "preferences": try rig.controller.savePreferences(preferences)
            case "next": try rig.controller.saveNextFirstTask("新事项", for: today.adding(days: 1))
            case "clear": try rig.controller.clearNextFirstTask()
            default: try rig.controller.recordArrival(ArrivalRecord(day: today, arrivedAt: rig.controller.now))
            }
        }
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        #expect(!rig.controller.perform { try save() })
        #expect(rig.controller.snapshot == before)
        #expect(rig.store.snapshot == before)
        #expect(rig.controller.errorMessage?.contains("测试注入的保存失败") == true)
        rig.store.failSaves = false
        try rig.controller.start(title: "失败之后开始", categoryID: nil)
        #expect(rig.controller.perform { try save() })
        #expect(rig.controller.currentSession?.title == "失败之后开始")
        #expect(rig.controller.snapshot != before)
        #expect(rig.controller.errorMessage == nil)
    }

    @Test("日界变化按原时刻重新归日，首件事项保留安排的统计日")
    func arrivalHistoryAndInputValidation() throws {
        let now = testDate("2026-11-02T05:00:00Z")
        let rig = try TestRig(now: now)
        let day = CalendarDay(year: 2026, month: 11, day: 2)
        let arrival = ArrivalRecord(day: day, arrivedAt: now)
        try rig.controller.recordArrival(arrival)
        try rig.controller.recordArrival(ArrivalRecord(day: day.adding(days: -1), arrivedAt: now.addingTimeInterval(-86400)))
        let task = NextFirstTask(day: day.adding(days: 1), title: "新事项")
        try rig.controller.saveNextFirstTask(task.title, for: task.day)
        try rig.controller.saveDayStartHour(6)
        #expect(rig.controller.snapshot.arrivals.map(\.day) == [day.adding(days: -2), day.adding(days: -1)])
        #expect(rig.controller.snapshot.arrivals.map(\.arrivedAt) == [now.addingTimeInterval(-86400), now])
        #expect(rig.controller.snapshot.nextFirstTask == task)
        #expect(DayBoundary(rig.controller.snapshot).day(containing: now) != arrival.day)
        let snapshot = rig.controller.snapshot
        #expect(try SnapshotCodec.decode(SnapshotCodec.encode(snapshot), now: now) == snapshot)
        #expect(throws: FocusDeskError.self) {
            try rig.controller.recordArrival(ArrivalRecord(day: day.adding(days: 1), arrivedAt: now.addingTimeInterval(1)))
        }
        #expect(throws: FocusDeskError.self) {
            try rig.controller.recordArrival(ArrivalRecord(day: day, arrivedAt: now))
        }
        #expect(throws: FocusDeskError.self) {
            try rig.controller.saveNextFirstTask("新事项", for: CalendarDay(year: 2026, month: 2, day: 30))
        }
        var preferences = ReminderPreferences()
        preferences.manualCriticalPercent = preferences.manualAttentionPercent
        #expect(throws: FocusDeskError.self) { try rig.controller.savePreferences(preferences) }
        #expect(rig.controller.snapshot == snapshot)
    }

    @Test("日界重新归日合并时取最早到达，保存失败保留原归属")
    func changingBoundaryCoalescesEarliestArrivalAtomically() throws {
        let rig = try TestRig(now: testDate("2026-11-02T08:00:00Z"))
        let day = CalendarDay(year: 2026, month: 11, day: 2)
        let first = ArrivalRecord(day: day.adding(days: -1), arrivedAt: testDate("2026-11-02T03:00:00Z"))
        let second = ArrivalRecord(day: day, arrivedAt: testDate("2026-11-02T05:00:00Z"))
        try rig.controller.recordArrival(first)
        try rig.controller.recordArrival(second)
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try rig.controller.saveDayStartHour(6) }
        #expect(rig.controller.snapshot == before && rig.store.snapshot == before)
        rig.store.failSaves = false
        try rig.controller.saveDayStartHour(6)
        #expect(rig.controller.snapshot.arrivals == [first])
        #expect(rig.controller.snapshot.dayStartHour == 6)
        #expect(rig.controller.snapshot == rig.store.snapshot)
    }

    @Test("到达归属在日界左闭右开且涵盖夏令时", arguments: ["UTC", "America/Los_Angeles"])
    func arrivalBelongsToHalfOpenStatisticalDay(_ zone: String) throws {
        var snapshot = validSnapshot(now: testDate("2026-11-03T12:00:00Z"))
        snapshot.timeZoneIdentifier = zone
        snapshot.dayStartHour = 1
        let boundary = DayBoundary(snapshot)
        let day = CalendarDay(year: 2026, month: 11, day: 1)
        let interval = boundary.interval(of: day)
        for instant in [interval.start, interval.end.addingTimeInterval(-0.125)] {
            snapshot.arrivals = [ArrivalRecord(day: day, arrivedAt: instant)]
            try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt)
        }
        for instant in [interval.start.addingTimeInterval(-0.125), interval.end] {
            snapshot.arrivals = [ArrivalRecord(day: day, arrivedAt: instant)]
            #expect(throws: FocusDeskError.self) { try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt) }
        }
    }

    @Test("V4 恢复保留待确认、设置与到达，失败不覆盖当前数据")
    func recoveryReplacementPreservesReminderData() throws {
        let source = try TestRig()
        let day = DayBoundary(source.controller.snapshot).day(containing: source.controller.now)
        try source.controller.recordArrival(ArrivalRecord(day: day, arrivedAt: source.controller.now))
        try source.controller.saveNextFirstTask("复习", for: day.adding(days: 1))
        var preferences = source.controller.snapshot.reminderPreferences
        preferences.pauseReminderMinutes = 17
        try source.controller.savePreferences(preferences)
        try source.controller.start(title: "原始工作", categoryID: nil)
        source.clock.advance(60)
        try source.controller.checkpoint()
        let now = source.controller.now.addingTimeInterval(120)
        let recovered = try SessionController(store: source.store, clock: TestClock(now: now))
        let incoming = try SnapshotCodec.decode(SnapshotCodec.encode(recovered.snapshot), now: now)
        #expect(incoming.recovery?.isPending == true)
        let receiver = try TestRig(now: now)
        let before = receiver.controller.snapshot
        receiver.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try receiver.controller.replace(with: incoming) }
        #expect(receiver.controller.snapshot == before && receiver.store.snapshot == before)
        receiver.store.failSaves = false
        try receiver.controller.replace(with: incoming)
        #expect(receiver.controller.isRecovering)
        #expect(receiver.controller.snapshot.reminderPreferences == preferences)
        #expect(receiver.controller.snapshot.arrivals == incoming.arrivals)
        #expect(receiver.controller.snapshot.nextFirstTask == incoming.nextFirstTask)
        #expect(receiver.controller.snapshot.sessions == incoming.sessions)
    }

    @Test("异步保护期间新增设置和到达，旧保护不能覆盖最新数据")
    func asynchronousProtectionMustMatchCurrentSnapshot() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let backup = try BackupService(directory: directory)
        let rig = try TestRig(now: testDate("2026-10-28T13:00:00Z"))
        let original = rig.controller.snapshot
        async let protection = backup.protect(original, now: rig.controller.now)
        var preferences = rig.controller.snapshot.reminderPreferences
        preferences.showsTitle = false
        try rig.controller.savePreferences(preferences)
        let day = DayBoundary(rig.controller.snapshot).day(containing: rig.controller.now)
        try rig.controller.recordArrival(ArrivalRecord(day: day, arrivedAt: rig.controller.now))
        let current = rig.controller.snapshot
        let protectedURL = try await protection
        #expect(try await backup.read(from: protectedURL, now: rig.controller.now) == original)
        let incoming = validSnapshot()
        #expect(throws: FocusDeskError.self) { try rig.controller.replace(with: incoming, expectedOriginal: original) }
        #expect(rig.controller.snapshot == current)
        let latestProtection = try await backup.protect(current, now: rig.controller.now)
        #expect(try await backup.read(from: latestProtection, now: rig.controller.now) == current)
        try rig.controller.replace(with: incoming, expectedOriginal: current)
        #expect(rig.controller.snapshot.sessions == incoming.sessions)
        #expect(rig.controller.snapshot.reminderPreferences == incoming.reminderPreferences)
        #expect(rig.controller.snapshot.arrivals == incoming.arrivals)
    }

    @Test("日界与收工冲突时拒绝提交，停用目标也不绕过")
    func boundaryMustNotInvalidateEndOfDay() throws {
        let rig = try TestRig()
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        try plan.saveGoal(DailyGoal(isEnabled: false, endOfDayMinutes: 360))
        let before = rig.controller.snapshot
        #expect(throws: FocusDeskError.self) { try rig.controller.saveDayStartHour(6) }
        #expect(rig.controller.snapshot == before)
    }
}
