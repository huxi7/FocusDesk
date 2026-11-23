/**
 * [INPUT]: 依赖 ReminderEngine 的纯值接口与独立快照，不连接通知、应用或数据库。
 * [OUTPUT]: 验证在场升级、离开回归、到达、稍后与动作提交，以及提醒内容的计数起点、代价事实与颜色等级；提供提醒测试时间驱动器。
 * [POS]: C 线状态机验收。按分钟驱动已知在场，用显式跳时验证未知区间。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

struct ReminderEngineHarness {
    var now: Date
    var snapshot: WorkspaceSnapshot
    var engine: ReminderEngine
    var notificationsAvailable = true

    init(at date: String = "2026-11-09T09:00:00Z", paused: Bool = true, present: Bool = true) {
        now = testDate(date)
        snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.reminderPreferences.wrapUpEnabled = false
        snapshot.reminderPreferences.paceColorEnabled = false
        if paused {
            var session = endedSession(title: "英语阅读", start: now.addingTimeInterval(-600), end: now)
            session.status = .paused
            session.endedAt = nil
            snapshot.sessions = [session]
        }
        let current = PresenceEvent(date: present ? now.addingTimeInterval(-3 * 3600) : now, state: .away)
        engine = ReminderEngine(now: now, current: current)
        if present { engine.receive(PresenceEvent(date: now, state: .present)) }
    }

    @discardableResult
    mutating func evaluate() -> ReminderOutput {
        engine.evaluate(snapshot: snapshot, now: now, notificationsAvailable: notificationsAvailable)
    }

    @discardableResult
    mutating func advance(_ seconds: Int) -> [ReminderOutput] {
        var remaining = seconds
        var result: [ReminderOutput] = []
        while remaining > 0 {
            let step = min(60, remaining)
            now = now.addingTimeInterval(TimeInterval(step))
            result.append(evaluate())
            remaining -= step
        }
        return result
    }

    mutating func presence(_ state: PresenceState, at date: Date? = nil) {
        engine.receive(PresenceEvent(date: date ?? now, state: state))
    }
}

@Suite("提醒引擎：在场与回合")
struct ReminderEngineTests {
    @Test("暂停在场 10、15、20 分钟逐级送达，重复求值无副作用")
    func pauseEscalation() throws {
        var rig = ReminderEngineHarness()
        #expect(rig.evaluate().arrivals.count == 1)
        #expect(rig.evaluate().arrivals.isEmpty)
        #expect(rig.advance(599).last?.presentation.severity == .normal)
        #expect(rig.advance(1).last?.presentation.severity == .attention)
        let notification = try #require(rig.advance(300).flatMap(\.notifications).first)
        #expect(notification.kind == .pause && notification.level == .notification)
        #expect(notification.title == "「英语阅读」已暂停15分")
        #expect(notification.detail == "09:00起 · 第2次提醒")
        #expect(notification.actions == [.resume, .end])
        #expect(rig.evaluate().notifications.isEmpty)
        let panel = try #require(rig.advance(300).compactMap(\.panel).first)
        #expect(panel.id == notification.id && panel.level == .panel)
        #expect(rig.evaluate().panel == nil)
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
        #expect(rig.engine.statistics.notificationCount == 1)
        #expect(rig.engine.statistics.panelCount == 1)
        #expect(rig.engine.statistics.ignoredRounds == 0)
    }

    @Test("暂停后离开不升级，长暂停回归只直达一次通知")
    func awayAndReturn() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        rig.advance(120)
        rig.presence(.away)
        let away = rig.advance(3600)
        #expect(away.flatMap(\.notifications).isEmpty)
        #expect(away.compactMap(\.panel).isEmpty)
        #expect(away.last?.presentation.text == "英语阅读 暂停 1:02:00")
        rig.presence(.present)
        let notification = try #require(rig.evaluate().notifications.first)
        rig.advance(120)
        rig.presence(.away)
        rig.advance(120)
        rig.presence(.present)
        #expect(rig.evaluate().notifications.isEmpty)
        let panel = try #require(rig.advance(180).compactMap(\.panel).first)
        #expect(panel.id == notification.id)
    }

    @Test("到达后离开，开工只累计在场分钟")
    func arrivalThenBreakfast() throws {
        var rig = ReminderEngineHarness(paused: false)
        let first = rig.evaluate()
        #expect(first.arrivals.first?.arrivedAt == rig.now)
        rig.advance(10 * 60)
        rig.presence(.away)
        #expect(rig.advance(60 * 60).last?.presentation.severity == .normal)
        rig.presence(.present)
        #expect(rig.evaluate().arrivals.isEmpty)
        #expect(rig.advance(20 * 60).last?.presentation.severity == .attention)
        let prompt = try #require(rig.advance(5 * 60).flatMap(\.notifications).first)
        #expect(prompt.kind == .start)
        #expect(prompt.title == "09:00到电脑前，已过1时35分")
        #expect(prompt.actions == [.open, .snooze])
    }

    @Test("首次离开不足三小时不产生到达，满三小时只输出一次")
    func longAbsenceArrival() {
        var rig = ReminderEngineHarness(paused: false, present: false)
        rig.evaluate()
        rig.advance(2 * 3600)
        rig.presence(.present)
        #expect(rig.evaluate().arrivals.isEmpty)
        rig.presence(.away)
        rig.advance(3 * 3600)
        rig.presence(.present)
        #expect(rig.evaluate().arrivals.count == 1)
        #expect(rig.evaluate().arrivals.isEmpty)
        rig.presence(.away)
        rig.advance(3 * 3600)
        rig.presence(.present)
        #expect(rig.evaluate().arrivals.isEmpty)
    }

    @Test("持久化到达优先，重启不覆盖")
    func persistedArrival() throws {
        var rig = ReminderEngineHarness(paused: false)
        let arrival = ArrivalRecord(day: DayBoundary(rig.snapshot).day(containing: rig.now), arrivedAt: rig.now.addingTimeInterval(-3600))
        rig.snapshot.arrivals = [arrival]
        #expect(rig.evaluate().arrivals.isEmpty)
        let prompt = try #require(rig.advance(35 * 60).flatMap(\.notifications).first)
        #expect(prompt.title.hasPrefix("08:00到电脑前"))
    }

    @Test("持续在场跨 04:00 不制造开工，跨午夜不重置统计日")
    func overnight() {
        var rig = ReminderEngineHarness(at: "2026-11-09T23:00:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 3 * 60)
        let arrival = rig.evaluate().arrivals.first
        let night = rig.advance(5 * 3600)
        #expect(night.flatMap(\.arrivals).isEmpty)
        #expect(arrival?.day.storageValue == "2026-11-09")
        #expect(night.last?.presentation.severity == .normal)
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
        #expect(rig.engine.statistics.notificationCount == 0)
    }

    @Test("拒绝通知跳过第二级，浮窗仍在原定二十分钟")
    func notificationDenied() {
        var rig = ReminderEngineHarness()
        rig.notificationsAvailable = false
        rig.evaluate()
        let before = rig.advance(1199)
        #expect(before.flatMap(\.notifications).isEmpty)
        #expect(before.compactMap(\.panel).isEmpty)
        #expect(rig.advance(1).last?.panel?.level == .panel)
        #expect(rig.engine.statistics.notificationCount == 0)
    }

    @Test("稍后累计三十分钟在场，再开新回合；关闭当日不再开工")
    func snoozeAndDismiss() throws {
        var rig = ReminderEngineHarness(paused: false)
        rig.evaluate()
        let first = try #require(rig.advance(35 * 60).flatMap(\.notifications).first)
        rig.engine.handle(action: .snooze, for: first.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [first.id])
        rig.advance(10 * 60)
        rig.presence(.away)
        rig.advance(3600)
        rig.presence(.present)
        #expect(rig.advance(1199).last?.presentation.severity == .normal)
        #expect(rig.advance(1).last?.presentation.severity == .attention)
        let second = try #require(rig.advance(300).flatMap(\.notifications).first)
        #expect(second.id != first.id)
        rig.engine.handle(action: .dismiss, for: second.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [second.id])
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
        #expect(rig.engine.statistics.executedRounds == 1)
        #expect(rig.engine.statistics.ignoredRounds == 1)
    }

    @Test("开始建议采用最近记录，没有记录时打开表单")
    func suggestedTitle() throws {
        for hasRecord in [true, false] {
            var rig = ReminderEngineHarness(paused: false)
            if hasRecord {
                rig.snapshot.sessions = [endedSession(title: "最近事项", start: rig.now.addingTimeInterval(-86400), end: rig.now.addingTimeInterval(-86000))]
            }
            rig.evaluate()
            let prompt = try #require(rig.advance(35 * 60).flatMap(\.notifications).first)
            #expect(prompt.actions == (hasRecord ? [.start(title: "最近事项"), .snooze] : [.open, .snooze]))
        }
    }

    // MARK: - 聚焦浮窗的计数起点、代价事实与颜色等级

    @Test("开工提醒从到达时刻计数，代价事实写目标差额与距收工")
    func startPromptStakesWithGoal() throws {
        var rig = ReminderEngineHarness(paused: false)
        let arrivedAt = rig.now
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600)
        #expect(rig.evaluate().arrivals.first?.arrivedAt == arrivedAt)
        let prompt = try #require(rig.advance(35 * 60).flatMap(\.notifications).first)
        #expect(prompt.kind == .start)
        #expect(prompt.since == arrivedAt)
        let stakes = try #require(prompt.stakes)
        #expect(stakes.hasPrefix("今日目标还差"))
        #expect(stakes.contains(" · 距收工"))
        #expect(stakes == "今日目标还差6时0分 · 距收工13时55分")
        #expect(prompt.severity == .attention)
    }

    @Test("没有每日目标时代价事实只写距收工")
    func startPromptStakesWithoutGoal() throws {
        var rig = ReminderEngineHarness(paused: false)
        rig.evaluate()
        let prompt = try #require(rig.advance(35 * 60).flatMap(\.notifications).first)
        let stakes = try #require(prompt.stakes)
        #expect(stakes.hasPrefix("距收工"))
        #expect(!stakes.contains("目标") && !stakes.contains(" · "))
        #expect(prompt.severity == .attention)
    }

    @Test("暂停提醒从暂停时刻计数")
    func pausePromptCountsFromPause() throws {
        var rig = ReminderEngineHarness()
        let pausedAt = rig.now
        rig.evaluate()
        let prompt = try #require(rig.advance(900).flatMap(\.notifications).first)
        #expect(prompt.kind == .pause)
        #expect(prompt.since == pausedAt)
        #expect(prompt.severity == .attention)
    }

    @Test("收工提醒不计数，没有动作与代价事实")
    func wrapUpPromptStatesFactsOnly() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T19:20:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.evaluate()
        let prompt = try #require(rig.advance(15 * 60).flatMap(\.notifications).first)
        #expect(prompt.kind == .wrapUp)
        #expect(prompt.since == nil)
        #expect(prompt.actions == [])
        #expect(prompt.stakes == nil)
        #expect(prompt.severity == .attention)
    }

    @Test("配速越过红线且保底未达时，提醒改报保底并升为红色")
    func criticalPaceReportsFloor() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T10:00:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 7 * 3600, endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.paceMode = .manual
        rig.snapshot.reminderPreferences.paceColorEnabled = true
        #expect(rig.evaluate().presentation.severity == .critical)
        let prompt = try #require(rig.advance(35 * 60).flatMap(\.notifications).first)
        #expect(prompt.kind == .start)
        #expect(prompt.severity == .critical)
        let stakes = try #require(prompt.stakes)
        #expect(stakes.hasPrefix("保底还差"))
        #expect(stakes == "保底还差2时0分 · 距收工9时25分")
    }

    @Test("恢复与结束只在快照提交后撤回，失败不记执行")
    func actionWaitsForCommit() throws {
        for action in [ReminderAction.resume, .end] {
            var rig = ReminderEngineHarness()
            rig.evaluate()
            let prompt = try #require(rig.advance(900).flatMap(\.notifications).first)
            rig.engine.handle(action: action, for: prompt.id, now: rig.now)
            #expect(rig.evaluate().withdrawIDs.isEmpty)
            #expect(rig.engine.statistics.executedRounds == 0)
            rig.snapshot.sessions[0].status = action == .resume ? .running : .ended
            let output = rig.evaluate()
            #expect(output.withdrawIDs == [prompt.id])
            #expect(rig.engine.statistics.executedRounds == 1)
            #expect(rig.engine.statistics.ignoredRounds == 0)
        }
    }

    @Test("开工提交新记录确认执行，未知关闭不计忽略")
    func startCommit() throws {
        var rig = ReminderEngineHarness(paused: false)
        rig.evaluate()
        let prompt = try #require(rig.advance(2100).flatMap(\.notifications).first)
        rig.engine.handle(action: .start(title: "数学"), for: prompt.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs.isEmpty)
        var session = endedSession(title: "数学", start: rig.now, end: rig.now)
        session.status = .running
        session.segments[0].endedAt = nil
        rig.snapshot.sessions = [session]
        #expect(rig.evaluate().withdrawIDs == [prompt.id])
        #expect(rig.engine.statistics.executedRounds == 1)
        rig.engine.handle(action: .dismiss, for: prompt.id, now: rig.now)
        #expect(rig.engine.statistics.ignoredRounds == 0)
    }

    @Test("回溯离开扣回误计在场，未来升级随校正延后")
    func retrospectiveAway() {
        var rig = ReminderEngineHarness()
        let start = rig.now
        rig.evaluate()
        #expect(rig.advance(10 * 60).last?.presentation.severity == .attention)
        rig.presence(.away, at: start.addingTimeInterval(8 * 60))
        #expect(rig.evaluate().presentation.severity == .normal)
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
        rig.presence(.present)
        #expect(rig.evaluate().notifications.count == 1)
        #expect(rig.advance(299).compactMap(\.panel).isEmpty)
        #expect(rig.advance(1).last?.panel != nil)
    }

    @Test("睡眠跳时与时钟回拨不补刷所有级别")
    func clockDiscontinuities() {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        rig.advance(540)
        rig.now = rig.now.addingTimeInterval(3600)
        #expect(rig.evaluate().presentation.severity == .normal)
        #expect(rig.evaluate().notifications.isEmpty)
        #expect(rig.advance(60).last?.presentation.severity == .attention)
        rig.now = rig.now.addingTimeInterval(-3600)
        #expect(rig.evaluate().notifications.isEmpty)
        #expect(rig.evaluate().panel == nil)
    }

    @Test("缩短阈值后同一时刻重复求值只推进一级")
    func repeatedTimestampDoesNotEscalate() {
        var rig = ReminderEngineHarness()
        rig.snapshot.reminderPreferences.pauseReminderMinutes = 60
        rig.evaluate()
        rig.advance(30 * 60)
        rig.snapshot.reminderPreferences.pauseReminderMinutes = 1
        #expect(rig.evaluate().presentation.severity == .attention)
        for _ in 0..<10 {
            let output = rig.evaluate()
            #expect(output.notifications.isEmpty && output.panel == nil)
        }
        #expect(rig.advance(299).flatMap(\.notifications).isEmpty)
        #expect(rig.advance(1).flatMap(\.notifications).count == 1)
        #expect(rig.evaluate().panel == nil)
        #expect(rig.advance(299).compactMap(\.panel).isEmpty)
        #expect(rig.advance(1).last?.panel != nil)
    }

    @Test("已送三级后收到回溯离开，回来不重复弹三级")
    func retrospectiveAwayAfterPanel() throws {
        var rig = ReminderEngineHarness()
        let start = rig.now
        rig.evaluate()
        let panel = try #require(rig.advance(1200).compactMap(\.panel).first)
        rig.presence(.away, at: start.addingTimeInterval(8 * 60))
        #expect(rig.evaluate().withdrawIDs.isEmpty)
        rig.advance(120)
        rig.presence(.present)
        #expect(rig.evaluate().notifications.isEmpty)
        #expect(rig.advance(1200).compactMap(\.panel).allSatisfy { $0.id == panel.id })
        #expect(rig.engine.statistics.panelCount == 1)
    }

    @Test("已经观察到贡献，当天删除记录也不重新开工")
    func observedContributionEndsStartForDay() {
        var rig = ReminderEngineHarness(paused: false)
        rig.snapshot.sessions = [endedSession(start: rig.now.addingTimeInterval(-600), end: rig.now)]
        rig.evaluate()
        rig.snapshot.sessions.removeAll()
        rig.evaluate()
        #expect(rig.advance(3600).flatMap(\.notifications).isEmpty)
    }
}
