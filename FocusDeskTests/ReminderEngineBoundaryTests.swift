/**
 * [INPUT]: 依赖 ReminderEngineHarness 的内存快照、在场事实与可控时间。
 * [OUTPUT]: 验证启动证明、重归统计日、离场静默与失败重试。
 * [POS]: 提醒边界验收。固定时间与系统事实，不调用真实系统服务。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("提醒引擎：事实边界")
struct ReminderEngineBoundaryTests {
    @Test("初始已在场不证明到达，登录注入三小时离场可产生到达")
    func startupProof() {
        var rig = ReminderEngineHarness(paused: false)
        rig.engine = ReminderEngine(now: rig.now, current: PresenceEvent(date: rig.now, state: .present))
        #expect(rig.evaluate().arrivals.isEmpty)
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
        rig.presence(.away)
        rig.advance(3 * 3600)
        rig.presence(.present)
        #expect(rig.evaluate().arrivals.first?.arrivedAt == rig.now)
        #expect(rig.advance(1800).last?.presentation.severity == .attention)
    }

    @Test("三小时离场跨统计日按回归时刻登记，重复事件不重复登记")
    func absenceAcrossDay() {
        var rig = ReminderEngineHarness(at: "2026-11-09T04:10:00Z", paused: false, present: false)
        rig.engine = ReminderEngine(now: rig.now,
            current: PresenceEvent(date: rig.now.addingTimeInterval(-3 * 3600), state: .away))
        rig.presence(.present)
        let first = rig.evaluate()
        #expect(first.arrivals.first?.day.storageValue == "2026-11-09")
        rig.presence(.present)
        #expect(rig.evaluate().arrivals.isEmpty)
    }

    @Test("历史到达按真实时刻重新归日，不更写历史事实")
    func arrivalRepartition() {
        var rig = ReminderEngineHarness(at: "2026-11-09T03:30:00Z", paused: false, present: false)
        let original = ArrivalRecord(day: CalendarDay(year: 2026, month: 11, day: 8), arrivedAt: rig.now)
        rig.snapshot.arrivals = [original]
        rig.snapshot.dayStartHour = 0
        rig.presence(.present)
        #expect(rig.evaluate().arrivals.isEmpty)
        #expect(rig.advance(1800).last?.presentation.severity == .attention)
        #expect(rig.snapshot.arrivals == [original])
        rig.snapshot.timeZoneIdentifier = "Asia/Shanghai"
        #expect(rig.evaluate().arrivals.isEmpty)
        #expect(rig.snapshot.arrivals == [original])
    }

    @Test("收工窗口离场不发送，返回仍在窗口才发送")
    func wrapUpAway() {
        var rig = ReminderEngineHarness(at: "2026-11-09T19:20:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.evaluate()
        rig.presence(.away)
        let away = rig.advance(15 * 60)
        #expect(away.flatMap(\.notifications).isEmpty)
        #expect(away.compactMap(\.panel).isEmpty)
        rig.presence(.present)
        #expect(rig.evaluate().presentation.severity == .attention)
        #expect(rig.advance(299).flatMap(\.notifications).isEmpty)
        #expect(rig.advance(1).flatMap(\.notifications).first?.kind == .wrapUp)
    }

    @Test("收工后跨新统计日持续在场，暂停也不重新投递")
    func quietUntilNewArrival() {
        var rig = ReminderEngineHarness(at: "2026-11-09T02:50:00Z")
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 3 * 60)
        rig.evaluate()
        let outputs = rig.advance(2 * 3600)
        #expect(outputs.flatMap(\.notifications).isEmpty)
        #expect(outputs.compactMap(\.panel).isEmpty)
        rig.presence(.away)
        rig.advance(3 * 3600)
        rig.presence(.present)
        #expect(rig.evaluate().notifications.first?.kind == .pause)
    }

    @Test("已确认零秒开始也取消当日开工，后续删除不重开")
    func zeroSecondStart() {
        var rig = ReminderEngineHarness(paused: false)
        rig.evaluate()
        rig.snapshot.sessions = [endedSession(start: rig.now, end: rig.now)]
        rig.evaluate()
        rig.snapshot.sessions.removeAll()
        rig.evaluate()
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
    }

    @Test("投递失败沿用 ID 与额度重试，离场期间等待返回")
    func failedDelivery() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let first = try #require(rig.advance(900).flatMap(\.notifications).first)
        rig.engine.deliveryFailed(for: first.id, level: .notification)
        rig.presence(.away)
        #expect(rig.evaluate().notifications.isEmpty)
        rig.presence(.present)
        let retry = try #require(rig.evaluate().notifications.first)
        #expect(retry.id == first.id)
        #expect(rig.engine.statistics.notificationCount == 1)
        let panel = try #require(rig.advance(300).compactMap(\.panel).first)
        rig.engine.deliveryFailed(for: panel.id, level: .panel)
        #expect(rig.evaluate().panel?.id == panel.id)
        #expect(rig.engine.statistics.panelCount == 1)
        rig.engine.handle(action: .dismiss, for: panel.id, now: rig.now)
        rig.engine.deliveryFailed(for: panel.id, level: .panel)
        #expect(rig.evaluate().panel == nil)
    }

    @Test("已到三级的浮窗离场保持，明确关闭只撤回一次")
    func panelStaysWhileAway() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let first = try #require(rig.advance(1200).compactMap(\.panel).first)
        rig.presence(.away)
        let away = rig.advance(3600)
        #expect(away.compactMap(\.panel).isEmpty)
        #expect(away.flatMap(\.withdrawIDs).isEmpty)
        rig.engine.handle(action: .dismiss, for: first.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [first.id])
        #expect(rig.evaluate().withdrawIDs.isEmpty)
    }

    @Test("计划与日界变化撤回旧通知，备注变化维持浮窗身份")
    func settingsInvalidateOldDelivery() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let notice = try #require(rig.advance(900).flatMap(\.notifications).first)
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600)
        #expect(rig.evaluate().withdrawIDs == [notice.id])
        #expect(rig.evaluate().notifications.isEmpty)
        let panel = try #require(rig.advance(300).compactMap(\.panel).first)
        #expect(panel.id == notice.id)
        rig.snapshot.sessions[0].note = "新备注"
        #expect(rig.evaluate().withdrawIDs.isEmpty)
        rig.snapshot.dayStartHour = 5
        #expect(rig.evaluate().withdrawIDs.contains(panel.id))
    }

    @Test("保存明日事项撤回旧通知后，同 ID 有效浮窗重新呈现且不重复扣额度")
    func nextFirstTaskChangeRestoresValidPanel() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let panel = try #require(rig.advance(1200).compactMap(\.panel).first)
        let tomorrow = DayBoundary(rig.snapshot).day(containing: rig.now).adding(days: 1)
        rig.snapshot.nextFirstTask = NextFirstTask(day: tomorrow, title: "明日复习")
        let output = rig.evaluate()
        #expect(output.withdrawIDs == [panel.id])
        #expect(output.panel?.id == panel.id)
        #expect(output.notifications.isEmpty)
        #expect(rig.engine.statistics.notificationCount == 1)
        #expect(rig.engine.statistics.panelCount == 1)
        #expect(rig.evaluate().panel == nil)
    }

    @Test("时区改动撤回旧回合并沿用当天已用额度")
    func quotaSurvivesTimeZoneChange() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let panel = try #require(rig.advance(1200).compactMap(\.panel).first)
        rig.snapshot.timeZoneIdentifier = "Asia/Shanghai"
        #expect(rig.evaluate().withdrawIDs.contains(panel.id))
        #expect(rig.engine.statistics.notificationCount == 1)
        #expect(rig.engine.statistics.panelCount == 1)
    }
}
