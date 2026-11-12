/**
 * [INPUT]: 依赖 ReminderEngine 的账本恢复、显式首启策略与在场重置，以及内存快照。
 * [OUTPUT]: 验证跨进程额度、轮次身份、忽略状态、自动分界与已确认在场余额。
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
    @Test("重启保留八通知三浮窗额度，换暂停轮次仍受限")
    func persistentQuota() throws {
        var rig = ReminderEngineHarness()
        rig.snapshot.reminderPreferences.pauseReminderMinutes = 1
        rig.snapshot.reminderPreferences.escalationMinutes = 1
        rig.persistArrival()
        for index in 0..<8 {
            rig.advance(180)
            if index < 7 {
                rig.snapshot.sessions[0].segments[0].endedAt = rig.now
                rig.evaluate()
            }
        }
        let saved = rig.evaluate().ledger
        #expect(saved.first?.notificationIDs.count == 8)
        #expect(saved.first?.panelIDs.count == 3)
        try rig.restart(ledger: saved)
        #expect(rig.evaluate().notifications.isEmpty)
        #expect(rig.evaluate().panel == nil)
        #expect(rig.engine.statistics.notificationCount == 8)
        #expect(rig.engine.statistics.panelCount == 3)
        rig.snapshot.sessions[0].segments[0].endedAt = rig.now
        rig.evaluate()
        let outputs = rig.advance(180)
        #expect(outputs.flatMap(\.notifications).isEmpty)
        #expect(outputs.compactMap(\.panel).isEmpty)
        #expect(outputs.last?.presentation.severity == .attention)
    }

    @Test("第二级重启不重发，同 ID 累计五分钟后进入第三级")
    func stableRoundAfterRestart() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        let notice = try #require(rig.advance(900).flatMap(\.notifications).first)
        let saved = rig.evaluate().ledger
        try rig.restart(ledger: saved, after: 3600)
        #expect(rig.evaluate().notifications.isEmpty)
        #expect(rig.advance(299).compactMap(\.panel).isEmpty)
        #expect(rig.advance(1).last?.panel?.id == notice.id)
        #expect(rig.engine.statistics.notificationCount == 1)
        #expect(rig.engine.statistics.panelCount == 1)
    }

    @Test("当前第三级重启恢复同 ID 浮窗，不再次扣额度或发声")
    func restorePanel() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        let first = try #require(rig.advance(1200).compactMap(\.panel).first)
        try rig.restart(ledger: rig.evaluate().ledger)
        let output = rig.evaluate()
        #expect(output.panel?.id == first.id)
        #expect(output.notifications.isEmpty)
        #expect(output.ledger.first?.panelIDs == [first.id])
        #expect(rig.evaluate().panel == nil)
    }

    @Test("忽略开工与暂停跨重启保持，次数不重复计入")
    func persistentDismissal() throws {
        for paused in [false, true] {
            var rig = ReminderEngineHarness(paused: paused)
            rig.persistArrival()
            let first = try #require(rig.advance(paused ? 900 : 2100).flatMap(\.notifications).first)
            rig.engine.handle(action: .dismiss, for: first.id, now: rig.now)
            let saved = rig.evaluate().ledger
            try rig.restart(ledger: saved)
            let outputs = rig.advance(3600)
            #expect(outputs.flatMap(\.notifications).isEmpty)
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
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
    }

    @Test("稍后重启只续算剩余在场时间，关闭期间不补计")
    func persistentSnooze() throws {
        var rig = ReminderEngineHarness(paused: false)
        rig.persistArrival()
        let first = try #require(rig.advance(2100).flatMap(\.notifications).first)
        rig.engine.handle(action: .snooze, for: first.id, now: rig.now)
        rig.evaluate()
        rig.advance(600)
        try rig.restart(ledger: rig.evaluate().ledger, after: 3600)
        #expect(rig.evaluate().presentation.severity == .normal)
        #expect(rig.advance(1199).last?.presentation.severity == .normal)
        #expect(rig.advance(1).last?.presentation.severity == .attention)
        let second = try #require(rig.advance(300).flatMap(\.notifications).first)
        #expect(second.id != first.id)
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
        #expect(rig.advance(59).last?.presentation.severity == .normal)
        #expect(rig.advance(1).last?.presentation.severity == .attention)
    }

    @Test("跨统计日清除旧活跃轮次，日期回拨沿用旧日额度")
    func dayArchive() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:40:00Z")
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 3 * 60)
        rig.persistArrival()
        rig.advance(1200)
        rig.advance(4 * 3600)
        let saved = rig.evaluate().ledger
        let yesterday = try #require(saved.first)
        #expect(yesterday.day.storageValue == "2026-11-09")
        #expect(yesterday.notificationIDs.count == 1)
        #expect(yesterday.activeRound == nil)
        rig.now = testDate("2026-11-09T23:55:00Z")
        try rig.restart(ledger: saved)
        #expect(rig.engine.statistics.notificationCount == 1)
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
        #expect(rig.advance(1800).last?.presentation.severity == .attention)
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
        #expect(rig.advance(1800).flatMap(\.notifications).isEmpty)
    }

    @Test("在场历史重置保留轮次已确认秒数与每日额度")
    func resetKeepsConfirmedPresence() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        rig.advance(540)
        rig.now = rig.now.addingTimeInterval(3600)
        rig.engine.receive(PresenceEvent(date: rig.now, state: .present, resetsHistory: true))
        let output = rig.evaluate()
        #expect(output.ledger.first?.activeRound?.confirmedPresenceSeconds == 540)
        #expect(rig.advance(60).last?.presentation.severity == .attention)
        let notice = try #require(rig.advance(300).flatMap(\.notifications).first)
        rig.engine.receive(PresenceEvent(date: rig.now, state: .present, resetsHistory: true))
        #expect(rig.evaluate().notifications.isEmpty)
        #expect(rig.evaluate().ledger.first?.notificationIDs == [notice.id])
        #expect(rig.engine.statistics.notificationCount == 1)
    }

    @Test("收工三级跨重启保留身份，已忽略收工不再发送")
    func persistentWrapUp() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T19:30:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.persistArrival()
        let notice = try #require(rig.advance(300).flatMap(\.notifications).first)
        try rig.restart(ledger: rig.evaluate().ledger)
        #expect(rig.evaluate().notifications.isEmpty)
        let panel = try #require(rig.advance(300).compactMap(\.panel).first)
        #expect(panel.id == notice.id)
        rig.engine.handle(action: .dismiss, for: panel.id, now: rig.now)
        try rig.restart(ledger: rig.evaluate().ledger)
        let outputs = rig.advance(600)
        #expect(outputs.flatMap(\.notifications).isEmpty)
        #expect(outputs.compactMap(\.panel).isEmpty)
        #expect(rig.engine.statistics.ignoredRounds == 1)
    }

    @Test("投递失败的检查点重启仍可同 ID 重试")
    func persistentDeliveryFailure() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        let notice = try #require(rig.advance(900).flatMap(\.notifications).first)
        rig.engine.deliveryFailed(for: notice.id, level: .notification)
        let saved = rig.engine.exportLedger()
        try rig.restart(ledger: saved)
        #expect(rig.evaluate().notifications.first?.id == notice.id)
        #expect(rig.engine.statistics.notificationCount == 1)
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
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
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

    @Test("回溯离场后的升级检查点不超过已确认在场时间")
    func correctedPromotionCheckpoint() throws {
        var rig = ReminderEngineHarness()
        let start = rig.now
        rig.persistArrival()
        rig.advance(1200)
        rig.presence(.away, at: start.addingTimeInterval(480))
        let saved = try #require(rig.evaluate().ledger.first?.activeRound)
        #expect(saved.confirmedPresenceSeconds == 480)
        #expect((saved.promotedPresenceSeconds ?? 0) <= saved.confirmedPresenceSeconds)
    }

    @Test("同一统计日修改时区后保留忽略状态，重启也不重开")
    func timeZoneKeepsDismissal() throws {
        var rig = ReminderEngineHarness()
        rig.persistArrival()
        let first = try #require(rig.advance(900).flatMap(\.notifications).first)
        rig.engine.handle(action: .dismiss, for: first.id, now: rig.now)
        rig.evaluate()
        rig.snapshot.timeZoneIdentifier = "Asia/Shanghai"
        let saved = rig.evaluate().ledger
        try rig.restart(ledger: saved)
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
        #expect(rig.engine.statistics.ignoredRounds == 1)
    }
}
