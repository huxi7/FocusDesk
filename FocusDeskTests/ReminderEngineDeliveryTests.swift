/**
 * [INPUT]: 依赖 ReminderEngineHarness 的独立快照与假时间。
 * [OUTPUT]: 验证每日额度、同 ID 更新、撤回、收工与统计日计数。
 * [POS]: C 线副作用输出验收；不执行系统通知或浮窗操作。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("提醒引擎：送达与撤回")
struct ReminderEngineDeliveryTests {
    @Test("每日最多八通知、三浮窗，同 ID 内容更新不耗额度")
    func quotasAndUpdates() throws {
        var rig = ReminderEngineHarness()
        rig.snapshot.reminderPreferences.pauseReminderMinutes = 1
        rig.snapshot.reminderPreferences.escalationMinutes = 1
        rig.evaluate()
        var notices: [ReminderPrompt] = []
        var panels: [ReminderPrompt] = []
        for index in 0..<9 {
            let outputs = rig.advance(180)
            notices += outputs.flatMap(\.notifications)
            panels += outputs.compactMap(\.panel)
            if index == 0 {
                let first = try #require(panels.first)
                let updated = try #require(rig.advance(60).compactMap(\.panel).last)
                #expect(updated.id == first.id)
                #expect(updated.title != first.title)
                #expect(rig.engine.statistics.panelCount == 1)
            }
            if index < 8 {
                rig.snapshot.sessions[0].segments[0].endedAt = rig.now
                rig.evaluate()
            }
        }
        #expect(notices.count == 8)
        #expect(Set(panels.map(\.id)).count == 3)
        #expect(rig.engine.statistics.notificationCount == 8)
        #expect(rig.engine.statistics.panelCount == 3)
        #expect(rig.evaluate().presentation.severity == .attention)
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
            #expect(output.notifications.isEmpty)
            #expect(rig.evaluate().withdrawIDs.isEmpty)
            #expect(rig.engine.statistics.ignoredRounds == 0)
        }
    }

    @Test("关闭开工提醒撤回通知，禁用期间不积攒下次回合")
    func disabledStart() throws {
        var rig = ReminderEngineHarness(paused: false)
        rig.evaluate()
        let prompt = try #require(rig.advance(2100).flatMap(\.notifications).first)
        rig.snapshot.reminderPreferences.startReminderEnabled = false
        #expect(rig.evaluate().withdrawIDs == [prompt.id])
        rig.advance(3600)
        rig.snapshot.reminderPreferences.startReminderEnabled = true
        #expect(rig.evaluate().presentation.severity == .normal)
        #expect(rig.advance(1799).last?.presentation.severity == .normal)
        #expect(rig.advance(1).last?.presentation.severity == .attention)
    }

    @Test("收工通知允许专注中发送，只发送一次且之后静默，不改记录")
    func wrapUpWhileRunning() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T19:20:00Z")
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600, endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.snapshot.sessions[0].status = .running
        rig.snapshot.sessions[0].segments[0].endedAt = nil
        let original = rig.snapshot
        rig.evaluate()
        #expect(rig.advance(599).flatMap(\.notifications).isEmpty)
        #expect(rig.advance(1).flatMap(\.notifications).isEmpty)
        let prompt = try #require(rig.advance(300).flatMap(\.notifications).first)
        #expect(prompt.kind == .wrapUp)
        #expect(prompt.title == "今日专注25分 · 目标6时0分")
        #expect(prompt.detail == "保底还差1时35分 · 已忽略0轮 · 20:00收工")
        #expect(prompt.actions == [.writeNextFirstTask])
        #expect(rig.evaluate().presentation.severity == .normal)
        let after = rig.advance(31 * 60)
        #expect(after.flatMap(\.notifications).isEmpty)
        #expect(after.flatMap(\.withdrawIDs).contains(prompt.id))
        #expect(rig.snapshot == original)
    }

    @Test("拒绝通知时收工沿用三级间隔，无目标不虚构目标")
    func wrapUpFallbackWithoutGoal() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:00:00Z", paused: false)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.notificationsAvailable = false
        #expect(rig.evaluate().presentation.severity == .attention)
        #expect(rig.advance(599).compactMap(\.panel).isEmpty)
        let prompt = try #require(rig.advance(1).last?.panel)
        #expect(prompt.kind == .wrapUp && prompt.level == .panel)
        #expect(prompt.title == "今日专注0秒")
        #expect(!prompt.detail.contains("保底"))
        #expect(rig.engine.statistics.panelCount == 1)
        #expect(rig.evaluate().panel == nil)
        rig.snapshot.reminderPreferences.wrapUpEnabled = false
        #expect(rig.evaluate().withdrawIDs == [prompt.id])
    }

    @Test("没有到达或晚于收工不补发，提前零分钟仅收工瞬间可发")
    func cutoffBoundaries() {
        var noArrival = ReminderEngineHarness(at: "2026-11-09T23:10:00Z", paused: false, present: false)
        noArrival.snapshot.reminderPreferences.wrapUpEnabled = true
        #expect(noArrival.evaluate().notifications.isEmpty)
        var late = ReminderEngineHarness(at: "2026-11-09T23:30:01Z", paused: false)
        late.snapshot.reminderPreferences.wrapUpEnabled = true
        #expect(late.evaluate().notifications.isEmpty)
        var exact = ReminderEngineHarness(at: "2026-11-09T23:29:00Z", paused: false)
        exact.snapshot.reminderPreferences.wrapUpEnabled = true
        exact.snapshot.reminderPreferences.wrapUpLeadMinutes = 0
        #expect(exact.evaluate().notifications.isEmpty)
        #expect(exact.advance(60).last?.presentation.severity == .attention)
        #expect(exact.engine.statistics.notificationCount == 0)
        #expect(exact.advance(1).flatMap(\.notifications).isEmpty)
    }

    @Test("统计日计数跨午夜保留，04:00 撤回并重置额度")
    func statisticsAcrossMidnight() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:40:00Z")
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 3 * 60)
        rig.evaluate()
        let prompt = try #require(rig.advance(1200).compactMap(\.panel).first)
        #expect(rig.engine.statistics.notificationCount == 1)
        #expect(rig.engine.statistics.panelCount == 1)
        #expect(rig.evaluate().arrivals.isEmpty)
        let outputs = rig.advance(4 * 3600)
        #expect(outputs.flatMap(\.withdrawIDs).contains(prompt.id))
        #expect(rig.engine.statistics.notificationCount == 0)
        #expect(rig.engine.statistics.panelCount == 0)
        #expect(outputs.flatMap(\.arrivals).isEmpty)
    }

    @Test("只有显式关闭才计忽略，收工如实列出轮数")
    func ignoredRoundSummary() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T22:00:00Z")
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.evaluate()
        let prompt = try #require(rig.advance(1200).compactMap(\.panel).first)
        #expect(rig.engine.statistics.ignoredRounds == 0)
        rig.engine.handle(action: .dismiss, for: prompt.id, now: rig.now)
        rig.engine.handle(action: .dismiss, for: prompt.id, now: rig.now)
        #expect(rig.engine.statistics.ignoredRounds == 1)
        let wrap = try #require(rig.advance(45 * 60).flatMap(\.notifications).first)
        #expect(wrap.detail.contains("已忽略1轮"))
        rig.engine.handle(action: .writeNextFirstTask, for: wrap.id, now: rig.now)
        #expect(rig.engine.statistics.executedRounds == 0)
        rig.engine.handle(action: .saveNextFirstTask(title: "明天阅读"), for: wrap.id, now: rig.now)
        let intent = try #require(rig.evaluate().nextFirstTask)
        #expect(intent.day == DayBoundary(rig.snapshot).day(containing: rig.now).adding(days: 1))
        #expect(rig.engine.statistics.executedRounds == 0)
        #expect(rig.evaluate().nextFirstTask == nil)
        #expect(rig.snapshot.nextFirstTask == nil)
        rig.snapshot.nextFirstTask = intent
        let committed = rig.evaluate()
        #expect(rig.engine.statistics.executedRounds == 1)
        #expect(committed.withdrawIDs.contains(wrap.id))
    }

    @Test("时钟按统计时区书写")
    func statisticalTimezone() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T04:07:00Z")
        rig.snapshot.timeZoneIdentifier = "Asia/Shanghai"
        rig.evaluate()
        let prompt = try #require(rig.advance(900).flatMap(\.notifications).first)
        #expect(prompt.detail == "12:07起 · 第2次提醒")
    }

    @Test("收工浮窗随运行累计更新，沿用 ID 和单次额度")
    func wrapUpPanelUpdates() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:00:00Z")
        rig.snapshot.sessions[0].status = .running
        rig.snapshot.sessions[0].segments[0].endedAt = nil
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.notificationsAvailable = false
        rig.evaluate()
        let first = try #require(rig.advance(600).compactMap(\.panel).first)
        let updated = try #require(rig.advance(60).compactMap(\.panel).last)
        #expect(first.id == updated.id)
        #expect(first.title != updated.title)
        #expect(rig.engine.statistics.panelCount == 1)
        #expect(rig.evaluate().panel == nil)
    }

    @Test("浮窗额度耗尽后收工只保留菜单栏提示")
    func wrapUpSharesPanelQuota() {
        var rig = ReminderEngineHarness(at: "2026-11-09T22:00:00Z")
        rig.snapshot.reminderPreferences.pauseReminderMinutes = 1
        rig.snapshot.reminderPreferences.escalationMinutes = 1
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.notificationsAvailable = false
        rig.evaluate()
        for _ in 0..<3 {
            rig.advance(180)
            rig.snapshot.sessions[0].segments[0].endedAt = rig.now
            rig.evaluate()
        }
        #expect(rig.engine.statistics.panelCount == 3)
        rig.snapshot.sessions[0].status = .ended
        rig.evaluate()
        let outputs = rig.advance(51 * 60)
        #expect(outputs.compactMap(\.panel).isEmpty)
        #expect(outputs.last?.presentation.severity == .attention)
        #expect(rig.engine.statistics.panelCount == 3)
    }

    @Test("收工优先收束暂停，沿用菜单栏、通知、浮窗三级且只有一声")
    func wrapUpConsolidatesPause() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T19:15:00Z")
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.evaluate()
        let before = rig.advance(15 * 60)
        #expect(before.flatMap(\.notifications).isEmpty)
        #expect(before.last?.presentation.severity == .attention)
        let notice = try #require(rig.advance(300).flatMap(\.notifications).first)
        #expect(notice.kind == .wrapUp)
        #expect(notice.detail.contains("「英语阅读」已暂停20分"))
        #expect(notice.detail.contains("19:15起"))
        #expect(rig.advance(299).flatMap(\.notifications).isEmpty)
        let panel = try #require(rig.advance(1).last?.panel)
        #expect(panel.id == notice.id && panel.kind == .wrapUp)
        #expect(rig.engine.statistics.notificationCount == 1)
        #expect(rig.engine.statistics.panelCount == 1)
        rig.engine.handle(action: .dismiss, for: panel.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [panel.id])
        #expect(rig.advance(600).flatMap(\.notifications).isEmpty)
        #expect(rig.engine.statistics.ignoredRounds == 1)
    }

    @Test("第二级时钟文本改变不重发，离场期间不投递")
    func notificationOnlyOnce() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let prompt = try #require(rig.advance(900).flatMap(\.notifications).first)
        #expect(rig.advance(240).flatMap(\.notifications).isEmpty)
        rig.presence(.away)
        let away = rig.advance(3600)
        #expect(away.flatMap(\.notifications).isEmpty)
        #expect(away.compactMap(\.panel).isEmpty)
        rig.presence(.present)
        #expect(rig.evaluate().notifications.isEmpty)
        #expect(rig.advance(60).last?.panel?.id == prompt.id)
        #expect(rig.engine.statistics.notificationCount == 1)
    }
}
