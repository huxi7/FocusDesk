/**
 * [INPUT]: 依赖 ReminderEngineHarness 的独立快照与假时间。
 * [OUTPUT]: 验证浮窗撤回、去重与收工倒计时边界。
 * [POS]: 引擎的浮窗输出验收，不创建窗口。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("提醒引擎：送达与撤回")
struct ReminderEngineDeliveryTests {
    @Test("不同暂停轮次均可提醒，同一轮只更新内容")
    func separatePausesAndUpdates() throws {
        var rig = ReminderEngineHarness()
        rig.snapshot.reminderPreferences.pauseReminderMinutes = 1
        rig.evaluate()
        var panels: [UUID] = []
        for _ in 0..<5 {
            let first = try #require(rig.advance(60).last?.panel)
            let updated = try #require(rig.advance(60).last?.panel)
            #expect(updated.id == first.id && updated.title != first.title)
            panels.append(first.id)
            rig.snapshot.sessions[0].segments[0].endedAt = rig.now
            #expect(rig.evaluate().withdrawIDs == [first.id])
        }
        #expect(Set(panels).count == 5)
    }

    @Test("关开关、结束、新记录、恢复确认均立即撤回失效提示")
    func invalidation() throws {
        for mode in 0..<4 {
            var rig = ReminderEngineHarness()
            rig.evaluate()
            let prompt = try #require(rig.advance(1200).compactMap(\.panel).first)
            switch mode {
            case 0: rig.snapshot.reminderPreferences.pauseReminderEnabled = false
            case 1: rig.snapshot.sessions[0].status = .ended
            case 2:
                rig.snapshot.sessions[0].status = .ended
                var session = endedSession(title: "新记录", start: rig.now, end: rig.now)
                session.status = .running
                rig.snapshot.sessions.append(session)
            default:
                rig.snapshot.recovery = RecoveryRecord(lastConfirmedAt: rig.now, pendingStart: rig.now.addingTimeInterval(-1), pendingEnd: rig.now)
            }
            let output = rig.evaluate()
            #expect(output.withdrawIDs == [prompt.id])
            #expect(output.panel == nil)
            #expect(rig.evaluate().withdrawIDs.isEmpty)
            #expect(rig.engine.statistics.ignoredRounds == 0)
        }
    }

    @Test("关闭开工提醒撤回浮窗，禁用期间不积攒下次回合")
    func disabledStart() throws {
        var rig = ReminderEngineHarness(paused: false)
        rig.evaluate()
        let prompt = try #require(rig.advance(1800).compactMap(\.panel).first)
        rig.snapshot.reminderPreferences.startReminderEnabled = false
        #expect(rig.evaluate().withdrawIDs == [prompt.id])
        rig.advance(3600)
        rig.snapshot.reminderPreferences.startReminderEnabled = true
        #expect(rig.evaluate().presentation.severity == .normal)
        #expect(rig.advance(1799).compactMap(\.panel).isEmpty)
        #expect(rig.advance(1).last?.panel?.kind == .start)
    }

    @Test("专注途中到达收工提醒窗口就弹一次，倒计时更新但不动计时记录")
    func wrapUpWhileRunning() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T19:20:00Z")
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600, endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.snapshot.sessions[0].status = .running
        rig.snapshot.sessions[0].segments[0].endedAt = nil
        let original = rig.snapshot
        rig.evaluate()
        #expect(rig.advance(25 * 60 - 1).compactMap(\.panel).isEmpty)
        let first = try #require(rig.advance(1).last?.panel)
        #expect(first.kind == .wrapUp && first.title == "距收工还有 15 分钟")
        #expect(first.detail == "计划收工 20:00")
        #expect(first.actions.isEmpty)
        let update = try #require(rig.advance(60).last?.panel)
        #expect(update.id == first.id && update.title == "距收工还有 14 分钟")
        #expect(update.detail == first.detail)
        rig.engine.handle(action: first.closeAction, for: first.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [first.id])
        #expect(rig.advance(15 * 60).compactMap(\.panel).isEmpty)
        #expect(rig.snapshot == original)
    }

    @Test("收工按钟点提醒，不依赖到达记录或目标状态", arguments: ["missing", "disabled", "reached", "unmet"])
    func wrapUpIgnoresGoal(_ state: String) throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:15:00Z", paused: false)
        rig.engine = ReminderEngine(now: rig.now, presence: .present)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        if state != "missing" {
            rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 3600, isEnabled: state != "disabled", floorSeconds: 1800)
        }
        if state == "reached" {
            rig.snapshot.sessions = [endedSession(start: rig.now.addingTimeInterval(-3600), end: rig.now)]
        }
        let output = rig.evaluate()
        #expect(output.arrivals.isEmpty && rig.snapshot.arrivals.isEmpty)
        let prompt = try #require(output.panel)
        #expect(prompt.kind == .wrapUp && prompt.title == "距收工还有 15 分钟")
        #expect(prompt.detail == "计划收工 23:30")
    }

    @Test("离场错过收工时段，过点回到电脑前不补发")
    func cutoffBoundaries() {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:10:00Z", paused: false, present: false)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.evaluate()
        #expect(rig.advance(20 * 60 + 1).compactMap(\.panel).isEmpty)
        rig.presence(.present)
        #expect(rig.evaluate().panel == nil)
    }

    @Test("账本已登记当天收束时跳过收工提醒；已显示时收起", arguments: [true, false])
    func alreadyWrappedUp(_ afterShowing: Bool) throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:15:00Z", paused: false)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        let shown = afterShowing ? try #require(rig.evaluate().panel).id : nil
        rig.snapshot.ritualState.lastRitualDay = DayBoundary(rig.snapshot).day(containing: rig.now)
        let output = rig.evaluate()
        #expect(output.panel == nil)
        #expect(output.withdrawIDs == (shown.map { [$0] } ?? []))
        #expect(rig.advance(10 * 60).compactMap(\.panel).isEmpty)
    }

    @Test("提前零分钟时在收工钟点提示，过点才回到电脑前则跳过", arguments: [true, false])
    func remindAtCutoff(_ alreadyPresent: Bool) {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:29:59Z", paused: false, present: alreadyPresent)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.snapshot.reminderPreferences.wrapUpLeadMinutes = 0
        #expect(rig.evaluate().panel == nil)
        rig.now = rig.now.addingTimeInterval(2)
        if !alreadyPresent { rig.presence(.present) }
        let output = rig.evaluate()
        #expect(output.panel?.title == (alreadyPresent ? "到计划收工时间了" : nil))
        let expired = rig.advance(59).last
        #expect(expired?.panel == nil)
        #expect(expired?.withdrawIDs == (output.panel.map { [$0.id] } ?? []))
    }

    @Test("时钟按统计时区书写")
    func statisticalTimezone() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T04:07:00Z")
        rig.snapshot.timeZoneIdentifier = "Asia/Shanghai"
        rig.evaluate()
        let prompt = try #require(rig.advance(600).compactMap(\.panel).first)
        #expect(prompt.detail == "12:07起")
    }

    @Test("收工时段替换暂停提醒，收工浮窗只接受关闭")
    func wrapUpConsolidatesPause() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T19:30:00Z")
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.evaluate()
        let paused = try #require(rig.advance(10 * 60).last?.panel)
        let output = try #require(rig.advance(5 * 60).last)
        #expect(output.withdrawIDs == [paused.id])
        let wrap = try #require(output.panel)
        #expect(wrap.kind == .wrapUp && wrap.detail == "计划收工 20:00")
        #expect(rig.snapshot.sessions.first?.status == .paused)
        rig.engine.handle(action: .snooze, for: wrap.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs.isEmpty)
        rig.engine.handle(action: wrap.closeAction, for: wrap.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [wrap.id])
        #expect(rig.advance(600).compactMap(\.panel).isEmpty)
    }

}
