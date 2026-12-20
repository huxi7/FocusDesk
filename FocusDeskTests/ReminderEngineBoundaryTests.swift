/**
 * [INPUT]: 依赖 ReminderEngineHarness 的内存快照、在场事实与可控时间。
 * [OUTPUT]: 验证启动证明、重归统计日、夏令时与回拨下的到达、离场静默与失败重试。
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
        #expect(rig.advance(3600).compactMap(\.panel).isEmpty)
        rig.presence(.away)
        rig.advance(3 * 3600)
        rig.presence(.present)
        #expect(rig.evaluate().arrivals.first?.arrivedAt == rig.now)
        #expect(rig.advance(1800).last?.panel?.kind == .start)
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
        #expect(rig.advance(1800).last?.panel?.kind == .start)
        #expect(rig.snapshot.arrivals == [original])
        rig.snapshot.timeZoneIdentifier = "Asia/Shanghai"
        #expect(rig.evaluate().arrivals.isEmpty)
        #expect(rig.snapshot.arrivals == [original])
    }

    @Test("重复小时按第一次日界取最早到达，下一日界不计入当日")
    func arrivalWindowAcrossRepeatedHour() {
        var rig = ReminderEngineHarness(at: "2026-11-01T09:15:00Z", paused: false)
        rig.snapshot.timeZoneIdentifier = "America/Los_Angeles"
        rig.snapshot.dayStartHour = 1
        let boundary = DayBoundary(rig.snapshot)
        let day = boundary.day(containing: rig.now)
        let interval = boundary.interval(of: day)
        let start = testDate("2026-11-01T08:00:00Z")
        let next = testDate("2026-11-02T09:00:00Z")
        rig.snapshot.arrivals = [
            ArrivalRecord(day: day.adding(days: -1), arrivedAt: start.addingTimeInterval(-1)),
            ArrivalRecord(day: day.adding(days: 1), arrivedAt: next)
        ]
        #expect(!rig.snapshot.hasArrival(in: interval))
        rig.snapshot.arrivals.append(ArrivalRecord(day: day, arrivedAt: rig.now))
        rig.snapshot.arrivals.append(ArrivalRecord(day: day.adding(days: -1), arrivedAt: start))
        let result = rig.evaluate()
        #expect(result.arrivals.isEmpty)
        #expect(result.ledger.last?.activeRound?.contextAt == start)
    }

    @Test("回拨后当日已有到达阻止重复登记，直到原时刻才开启轮次")
    func arrivalAfterRollback() {
        var rig = ReminderEngineHarness(paused: false)
        let later = rig.now.addingTimeInterval(60)
        let day = DayBoundary(rig.snapshot).day(containing: later)
        rig.snapshot.arrivals = [ArrivalRecord(day: day, arrivedAt: later)]
        let before = rig.evaluate()
        #expect(before.arrivals.isEmpty)
        #expect(before.ledger.last?.activeRound == nil)
        #expect(rig.advance(60).last?.ledger.last?.activeRound?.contextAt == later)
    }

    @Test("收工窗口离场不弹，窗口内返回按实际剩余时间提醒")
    func wrapUpAway() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:10:00Z", paused: false)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.evaluate()
        rig.presence(.away)
        #expect(rig.advance(13 * 60).compactMap(\.panel).isEmpty)
        rig.presence(.present)
        let output = rig.evaluate()
        let prompt = try #require(output.panel)
        #expect(prompt.kind == .wrapUp && prompt.title == "距收工还有 7 分钟")
        #expect(prompt.detail == "计划收工 23:30")
        #expect(rig.advance(7 * 60).last?.withdrawIDs == [prompt.id])
    }

    @Test("收工后跨新统计日持续在场，暂停也不重新投递")
    func quietUntilNewArrival() {
        var rig = ReminderEngineHarness(at: "2026-11-09T02:50:00Z")
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 3 * 60)
        rig.evaluate()
        let outputs = rig.advance(2 * 3600)
        #expect(outputs.compactMap(\.panel).isEmpty)
        rig.presence(.away)
        rig.advance(3 * 3600)
        rig.presence(.present)
        #expect(rig.evaluate().panel?.kind == .pause)
    }

    @Test("已确认零秒开始也取消当日开工，后续删除不重开")
    func zeroSecondStart() {
        var rig = ReminderEngineHarness(paused: false)
        rig.evaluate()
        rig.snapshot.sessions = [endedSession(start: rig.now, end: rig.now)]
        rig.evaluate()
        rig.snapshot.sessions.removeAll()
        rig.evaluate()
        #expect(rig.advance(3600).compactMap(\.panel).isEmpty)
    }

    @Test("延期呈现沿用 ID，离场时等到回归再重算文案")
    func failedDelivery() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let first = try #require(rig.advance(600).last?.panel)
        rig.engine.deferPanel(first.id)
        rig.presence(.away)
        #expect(rig.advance(180).compactMap(\.panel).isEmpty)
        rig.presence(.present)
        let retry = try #require(rig.evaluate().panel)
        #expect(retry.id == first.id && retry.title != first.title)
        #expect(rig.evaluate().panel == nil)
    }

    @Test("已显示的浮窗离场保持，明确关闭只撤回一次")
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

    @Test("更新计划或备注维持有效浮窗身份，日界变化撤回")
    func settingsUpdatePanel() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let panel = try #require(rig.advance(600).last?.panel)
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600)
        let update = rig.evaluate()
        #expect(update.withdrawIDs.isEmpty && update.panel?.id == panel.id)
        rig.snapshot.sessions[0].note = "新备注"
        #expect(rig.evaluate().withdrawIDs.isEmpty)
        rig.snapshot.dayStartHour = 5
        #expect(rig.evaluate().withdrawIDs.contains(panel.id))
    }

    @Test("菜单栏偏好变化不会收起已显示的提醒")
    func unrelatedPreferenceKeepsPanel() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let panel = try #require(rig.advance(600).last?.panel)
        rig.snapshot.reminderPreferences.showsTitle.toggle()
        let output = rig.evaluate()
        #expect(output.withdrawIDs.isEmpty)
        #expect(output.panel == nil)
        rig.engine.handle(action: panel.closeAction, for: panel.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [panel.id])
    }

}
