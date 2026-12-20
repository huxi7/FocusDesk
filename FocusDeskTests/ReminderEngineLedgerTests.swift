/**
 * [INPUT]: 依赖 ReminderEngine 的账本恢复、显式首启策略与在场重置，以及内存快照。
 * [OUTPUT]: 验证乱序与回拨、轮次身份、旧账本与已确认在场时长的恢复。覆盖旧版稍后账本跨过新版门槛。
 * [POS]: 提醒检查点验收。用 JSON 往返模拟持久边界，不调用平台与真实工作区。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

extension ReminderEngineHarness {
    mutating func persistArrival() {
        snapshot.arrivals = evaluate().arrivals
    }

    mutating func restart(ledger: [ReminderDayLedger], after seconds: Int = 0) throws {
        now = now.addingTimeInterval(TimeInterval(seconds))
        let saved = try JSONDecoder().decode([ReminderDayLedger].self, from: JSONEncoder().encode(ledger))
        engine = ReminderEngine(now: now, current: PresenceEvent(date: now, state: .present))
        engine.restoreLedger(saved, snapshot: snapshot, now: now)
    }
}

@Suite("提醒引擎：账本重启")
struct ReminderEngineLedgerTests {
    @Test("乱序恢复按日排序且同日取末条，跨日回拨补齐中间日期并保留已导出的快照")
    func orderedLedgerAfterRollback() throws {
        var rig = ReminderEngineHarness()
        rig.snapshot.reminderPreferences.paceMode = .manual
        rig.persistArrival()
        let boundary = DayBoundary(rig.snapshot)
        let today = boundary.day(containing: rig.now)
        let older = ReminderDayLedger(day: today.adding(days: -3), notificationIDs: [UUID()])
        let missing = today.adding(days: -2)
        let yesterday = ReminderDayLedger(day: today.adding(days: -1), executedRounds: 2)
        let latest = ReminderDayLedger(day: today, panelIDs: [UUID()], ignoredRounds: 3, hasFocused: true)
        try rig.restart(ledger: [ReminderDayLedger(day: today), yesterday, older, latest])

        let restored = rig.evaluate().ledger
        #expect(restored.map(\.day) == [older.day, yesterday.day, today])
        #expect(restored.last?.ignoredRounds == latest.ignoredRounds)
        #expect(restored.last?.activeRound?.confirmedPresenceSeconds == 0)
        let pending = try #require(rig.advance(60).last?.ledger)
        #expect(pending.last?.activeRound?.confirmedPresenceSeconds == 60)
        #expect(rig.evaluate().ledger == pending)

        rig.now = boundary.start(of: missing)
        let rolledBack = rig.evaluate().ledger
        #expect(rolledBack == [older, ReminderDayLedger(day: missing), yesterday, latest])
        #expect(rig.evaluate().ledger == rolledBack)
        #expect(restored.last?.activeRound?.confirmedPresenceSeconds == 0)
        #expect(pending.last?.activeRound?.confirmedPresenceSeconds == 60)
    }

    @Test("旧账本额度已满仍可弹窗，并保留历史记录")
    func legacyQuotaDoesNotBlock() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        rig.advance(540)
        var saved = rig.evaluate().ledger
        saved[0].notificationIDs = (0..<8).map { _ in UUID() }
        saved[0].panelIDs = Array(saved[0].notificationIDs.prefix(3))
        try rig.restart(ledger: saved)
        let output = try #require(rig.advance(60).last)
        #expect(output.panel?.kind == .pause)
        #expect(output.ledger.first?.notificationIDs == saved[0].notificationIDs)
        #expect(output.ledger.first?.panelIDs == saved[0].panelIDs)
    }

    @Test("旧通知级账本可恢复同 ID，并在符合新阈值时直接弹窗")
    func stableRoundAfterRestart() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        rig.advance(540)
        var saved = rig.evaluate().ledger
        let id = try #require(saved[0].activeRound?.id)
        saved[0].activeRound?.level = .notification
        saved[0].activeRound?.confirmedPresenceSeconds = 15 * 60
        saved[0].activeRound?.notificationAttempted = true
        try rig.restart(ledger: saved, after: 3600)
        #expect(rig.evaluate().panel?.id == id)
        #expect(rig.evaluate().panel == nil)
    }

    @Test("当前浮窗重启恢复同 ID")
    func restorePanel() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        let first = try #require(rig.advance(1200).compactMap(\.panel).first)
        try rig.restart(ledger: rig.evaluate().ledger)
        let output = rig.evaluate()
        #expect(output.panel?.id == first.id)
        #expect(rig.evaluate().panel == nil)
    }

    @Test("旧版忽略开工与暂停跨重启保持")
    func persistentDismissal() throws {
        for paused in [false, true] {
            var rig = ReminderEngineHarness(paused: paused)
            rig.persistArrival()
            let first = try #require(rig.advance(paused ? 600 : 1800).last?.panel)
            rig.engine.handle(action: .dismiss, for: first.id, now: rig.now)
            let saved = rig.evaluate().ledger
            try rig.restart(ledger: saved)
            let outputs = rig.advance(3600)
            #expect(outputs.compactMap(\.panel).isEmpty)
            #expect(rig.engine.statistics.ignoredRounds == 1)
        }
    }

    @Test("已确认工作删除后重启仍不再次开工")
    func persistentHasFocused() throws {
        var rig = ReminderEngineHarness(paused: false)
        rig.persistArrival()
        rig.snapshot.sessions = [endedSession(start: rig.now, end: rig.now)]
        let saved = rig.evaluate().ledger
        rig.snapshot.sessions = []
        try rig.restart(ledger: saved)
        #expect(rig.advance(3600).compactMap(\.panel).isEmpty)
    }

    @Test("开工与暂停稍后重启只续算已确认在场时间", arguments: [false, true])
    func persistentSnooze(_ paused: Bool) throws {
        var rig = ReminderEngineHarness(paused: paused)
        rig.persistArrival()
        let first = try #require(rig.advance(paused ? 600 : 1800).last?.panel)
        rig.engine.handle(action: first.closeAction, for: first.id, now: rig.now)
        rig.evaluate()
        rig.advance(4 * 60)
        try rig.restart(ledger: rig.evaluate().ledger, after: 3600)
        #expect(rig.evaluate().panel == nil)
        #expect(rig.advance(6 * 60 - 1).compactMap(\.panel).isEmpty)
        let second = try #require(rig.advance(1).last?.panel)
        #expect(second.id != first.id && second.kind == first.kind)
    }

    @Test("旧账本的稍后时间已满十分钟，恢复后直接弹窗")
    func legacySnoozeAlreadyDue() throws {
        var rig = ReminderEngineHarness(paused: false)
        rig.persistArrival()
        let first = try #require(rig.advance(1800).last?.panel)
        rig.engine.handle(action: .snooze, for: first.id, now: rig.now)
        var saved = rig.evaluate().ledger
        try #require(saved.count == 1)
        saved[0].snoozedPresenceSeconds = 12 * 60
        try rig.restart(ledger: saved)
        let output = rig.evaluate()
        #expect(output.ledger.first?.snoozedPresenceSeconds == nil)
        #expect(output.panel?.kind == .start)
    }

    @Test("关闭与睡眠未知区间不补计，保留已确认九分钟")
    func restartDoesNotCountAbsence() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        rig.advance(540)
        let saved = rig.evaluate().ledger
        #expect(saved.first?.activeRound?.confirmedPresenceSeconds == 540)
        try rig.restart(ledger: saved, after: 3600)
        #expect(rig.evaluate().presentation.severity == .normal)
        #expect(rig.advance(59).last?.panel == nil)
        #expect(rig.advance(1).last?.panel?.kind == .pause)
    }

    @Test("跨统计日清除旧活跃轮次")
    func dayArchive() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:40:00Z")
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 3 * 60)
        rig.persistArrival()
        rig.advance(1200)
        rig.advance(4 * 3600)
        let saved = rig.evaluate().ledger
        let yesterday = try #require(saved.first)
        #expect(yesterday.day.storageValue == "2026-11-09")
        #expect(yesterday.activeRound == nil)
        rig.now = testDate("2026-11-09T23:55:00Z")
        try rig.restart(ledger: saved)
        #expect(rig.evaluate().ledger.count == 2)
    }

    @Test("新首启入口显式登记，到达或账本已有时拒绝重复")
    func explicitInitialArrival() throws {
        var rig = ReminderEngineHarness(paused: false, present: false)
        rig.engine = ReminderEngine(now: rig.now, presence: .present)
        rig.engine.restoreLedger([], snapshot: rig.snapshot, now: rig.now)
        rig.engine.registerInitialArrival(snapshot: rig.snapshot, now: rig.now)
        let first = rig.evaluate()
        #expect(first.arrivals.first?.arrivedAt == rig.now)
        #expect(rig.advance(1800).last?.panel?.kind == .start)
        try rig.restart(ledger: first.ledger)
        rig.engine.registerInitialArrival(snapshot: rig.snapshot, now: rig.now)
        #expect(rig.evaluate().arrivals.isEmpty)
    }

    @Test("首次启动离场时生成空账本，首次在场凭启动资格登记到达")
    func delayedInitialArrival() {
        var rig = ReminderEngineHarness(paused: false, present: false)
        rig.engine.restoreLedger([], snapshot: rig.snapshot, now: rig.now)
        let emptyLedger = rig.evaluate().ledger
        #expect(emptyLedger.count == 1)
        rig.advance(600)
        rig.presence(.present)
        rig.engine.registerInitialArrival(snapshot: rig.snapshot, now: rig.now)
        #expect(rig.evaluate().arrivals.isEmpty)
        rig.engine.registerInitialArrival(snapshot: rig.snapshot, now: rig.now, allowExistingLedger: true)
        let output = rig.evaluate()
        #expect(output.arrivals.first?.arrivedAt == rig.now)
        rig.engine.registerInitialArrival(snapshot: rig.snapshot, now: rig.now, allowExistingLedger: true)
        #expect(rig.evaluate().arrivals.isEmpty)
    }

    @Test("在场历史重置切断旧离场起点，墙钟前跳不制造到达")
    func resetDropsOldAbsence() {
        var rig = ReminderEngineHarness(paused: false, present: false)
        rig.evaluate()
        rig.now = rig.now.addingTimeInterval(3 * 3600)
        rig.engine.receive(PresenceEvent(date: rig.now, state: .away, resetsHistory: true))
        rig.presence(.present)
        #expect(rig.evaluate().arrivals.isEmpty)
        #expect(rig.advance(1800).compactMap(\.panel).isEmpty)
    }

    @Test("在场历史重置保留轮次已确认秒数与浮窗身份")
    func resetKeepsConfirmedPresence() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        rig.advance(540)
        rig.now = rig.now.addingTimeInterval(3600)
        rig.engine.receive(PresenceEvent(date: rig.now, state: .present, resetsHistory: true))
        let output = rig.evaluate()
        #expect(output.ledger.first?.activeRound?.confirmedPresenceSeconds == 540)
        let panel = try #require(rig.advance(60).last?.panel)
        rig.engine.receive(PresenceEvent(date: rig.now, state: .present, resetsHistory: true))
        #expect(rig.evaluate().panel == nil)
        #expect(rig.evaluate().ledger.first?.activeRound?.id == panel.id)
    }

    @Test("收工跨重启保留身份，关闭后不再弹")
    func persistentWrapUp() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T19:45:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.persistArrival()
        let saved = rig.evaluate().ledger
        let id = try #require(saved.first?.wrapUpRound?.id)
        try rig.restart(ledger: saved)
        let panel = try #require(rig.evaluate().panel)
        #expect(panel.id == id)
        rig.engine.handle(action: .dismiss, for: panel.id, now: rig.now)
        try rig.restart(ledger: rig.evaluate().ledger)
        let outputs = rig.advance(600)
        #expect(outputs.compactMap(\.panel).isEmpty)
        #expect(rig.engine.statistics.ignoredRounds == 1)
    }

    @Test("默认首启登记拒绝已有工作，显式启动资格允许升级当天登记")
    func initialArrivalRequiresEmptyDay() {
        var rig = ReminderEngineHarness(paused: false, present: false)
        rig.snapshot.sessions = [endedSession(start: rig.now, end: rig.now)]
        rig.engine = ReminderEngine(now: rig.now, presence: .present)
        rig.engine.restoreLedger([], snapshot: rig.snapshot, now: rig.now)
        rig.engine.registerInitialArrival(snapshot: rig.snapshot, now: rig.now)
        #expect(rig.evaluate().arrivals.isEmpty)
        rig.engine.registerInitialArrival(snapshot: rig.snapshot, now: rig.now, allowExistingLedger: true)
        #expect(rig.evaluate().arrivals.first?.arrivedAt == rig.now)
        #expect(rig.advance(3600).compactMap(\.panel).isEmpty)
    }

    @Test("无效求值时刻保留已确认账本，不能清空每日额度")
    func invalidClockKeepsLedger() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        rig.advance(900)
        let saved = rig.evaluate().ledger
        rig.now = Date(timeIntervalSinceReferenceDate: .nan)
        #expect(rig.evaluate().ledger == saved)
    }

    @Test("回溯离场后校正已确认在场时间并保留浮窗身份")
    func correctedPromotionCheckpoint() throws {
        var rig = ReminderEngineHarness()
        let start = rig.now
        rig.persistArrival()
        rig.advance(1200)
        rig.presence(.away, at: start.addingTimeInterval(480))
        let saved = try #require(rig.evaluate().ledger.first?.activeRound)
        #expect(saved.confirmedPresenceSeconds == 480)
        #expect(saved.level == .panel)
    }

    @Test("同一统计日修改时区后保留忽略状态，重启也不重开")
    func timeZoneKeepsDismissal() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        let first = try #require(rig.advance(600).last?.panel)
        rig.engine.handle(action: .dismiss, for: first.id, now: rig.now)
        rig.evaluate()
        rig.snapshot.timeZoneIdentifier = "Asia/Shanghai"
        let saved = rig.evaluate().ledger
        try rig.restart(ledger: saved)
        #expect(rig.advance(3600).compactMap(\.panel).isEmpty)
        #expect(rig.engine.statistics.ignoredRounds == 1)
    }

    @Test("恢复账本同步已移除的最近事项集合，避免重启首轮误重算")
    func restoreLedgerSyncsHiddenRecentsCache() throws {
        var rig = ReminderEngineHarness(paused: false)
        let hidden = endedSession(title: "已移除事项", start: rig.now.addingTimeInterval(-7200), end: rig.now.addingTimeInterval(-3600))
        rig.snapshot.sessions = [hidden]
        rig.snapshot.hiddenRecentSessionIDs = [hidden.id]
        try rig.restart(ledger: [])
        #expect(rig.engine.cachedHiddenRecents == [hidden.id])
        #expect(rig.engine.facts?.latestTitle == nil)
    }
}
