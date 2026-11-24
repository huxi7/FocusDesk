/**
 * [INPUT]: 依赖 ReminderEngine 的纯值接口与独立快照，不连接应用或数据库。
 * [OUTPUT]: 验证在场触发、离开回归、到达、稍后与动作提交，以及提醒内容的计数起点、代价事实与颜色等级；提供提醒测试时间驱动器。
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
        engine.evaluate(snapshot: snapshot, now: now)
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
    @Test("暂停到十分钟直接弹窗，菜单栏不因提醒变色")
    func pauseAtThreshold() throws {
        var rig = ReminderEngineHarness()
        #expect(rig.evaluate().arrivals.count == 1)
        #expect(rig.evaluate().arrivals.isEmpty)
        #expect(rig.advance(599).compactMap(\.panel).isEmpty)
        let output = try #require(rig.advance(1).last)
        let panel = try #require(output.panel)
        #expect(output.presentation.severity == .normal)
        #expect(panel.kind == .pause && panel.closeAction == .snooze)
        #expect(panel.title == "「英语阅读」已暂停10分")
        #expect(panel.detail == "09:00起")
        #expect(panel.actions == [.resume, .end])
        #expect(rig.evaluate().panel == nil)
        #expect(rig.advance(3600).compactMap(\.panel).allSatisfy { $0.id == panel.id })
        #expect(rig.engine.statistics.ignoredRounds == 0)
    }

    @Test("长暂停回到电脑前直接弹窗，点叉后回归仍须累计十分钟")
    func awayAndReturn() throws {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        rig.advance(120)
        rig.presence(.away)
        let away = rig.advance(3600)
        #expect(away.compactMap(\.panel).isEmpty)
        #expect(away.last?.presentation.text == "英语阅读 暂停 1:02:00")
        rig.presence(.present)
        let panel = try #require(rig.evaluate().panel)
        rig.engine.handle(action: panel.closeAction, for: panel.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [panel.id])
        rig.advance(120)
        rig.presence(.away)
        rig.advance(3600)
        rig.presence(.present)
        #expect(rig.evaluate().panel == nil)
        #expect(rig.advance(479).compactMap(\.panel).isEmpty)
        let second = try #require(rig.advance(1).last?.panel)
        #expect(second.kind == .pause && second.id != panel.id)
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
        #expect(rig.advance(20 * 60 - 1).compactMap(\.panel).isEmpty)
        let prompt = try #require(rig.advance(1).last?.panel)
        #expect(prompt.kind == .start)
        #expect(prompt.title == "09:00到电脑前，已过1时30分")
        #expect(prompt.actions.isEmpty)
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
        let prompt = try #require(rig.advance(30 * 60).compactMap(\.panel).first)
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
        #expect(rig.advance(3600).compactMap(\.panel).isEmpty)
    }


    @Test("开工点叉累计十分钟在场后再弹，可明确停到明天")
    func snoozeAndDismiss() throws {
        var rig = ReminderEngineHarness(paused: false)
        rig.evaluate()
        let first = try #require(rig.advance(30 * 60).compactMap(\.panel).first)
        rig.engine.handle(action: .snooze, for: first.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [first.id])
        rig.advance(4 * 60)
        rig.presence(.away)
        #expect(rig.advance(3600).last?.presentation.severity == .normal)
        rig.presence(.present)
        #expect(rig.advance(6 * 60 - 1).compactMap(\.panel).isEmpty)
        let second = try #require(rig.advance(1).last?.panel)
        #expect(second.id != first.id)
        rig.engine.handle(action: .dismiss, for: second.id, now: rig.now)
        #expect(rig.evaluate().withdrawIDs == [second.id])
        #expect(rig.advance(3600).compactMap(\.panel).isEmpty)
        #expect(rig.engine.statistics.executedRounds == 1)
        #expect(rig.engine.statistics.ignoredRounds == 1)
    }

    @Test("开工预填最近的历史事项名，没有记录时留空", arguments: [true, false])
    func suggestedTitle(_ hasRecord: Bool) throws {
        var rig = ReminderEngineHarness(paused: false)
        if hasRecord {
            rig.snapshot.sessions = [
                endedSession(title: "最近事项", start: rig.now.addingTimeInterval(-86_400), end: rig.now.addingTimeInterval(-86_000)),
                endedSession(title: "更早的事项", start: rig.now.addingTimeInterval(-172_800), end: rig.now.addingTimeInterval(-172_400))
            ]
        }
        rig.evaluate()
        let prompt = try #require(rig.advance(30 * 60).last?.panel)
        #expect(prompt.actions == (hasRecord ? [.start(title: "最近事项")] : []))
    }

    // MARK: - 浮窗计数与呈现

    @Test("开工从到达时刻计数，无论是否设目标都只显示开工事实", arguments: [true, false])
    func startPromptCountsFromArrival(_ hasGoal: Bool) throws {
        var rig = ReminderEngineHarness(paused: false)
        let arrivedAt = rig.now
        if hasGoal { rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600) }
        #expect(rig.evaluate().arrivals.first?.arrivedAt == arrivedAt)
        let prompt = try #require(rig.advance(30 * 60).last?.panel)
        #expect(prompt.kind == .start)
        #expect(prompt.since == arrivedAt)
        #expect(prompt.detail == "09:00起")
        #expect(prompt.stakes == nil)
    }

    @Test("暂停提醒从暂停时刻计数")
    func pausePromptCountsFromPause() throws {
        var rig = ReminderEngineHarness()
        let pausedAt = rig.now
        rig.evaluate()
        let prompt = try #require(rig.advance(600).compactMap(\.panel).first)
        #expect(prompt.kind == .pause)
        #expect(prompt.since == pausedAt)
        #expect(prompt.stakes == "距收工14时20分")
    }

    @Test("收工提醒只显示收工时间和当天事实")
    func wrapUpPromptStatesFactsOnly() throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T19:35:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.wrapUpEnabled = true
        rig.evaluate()
        let prompt = try #require(rig.advance(10 * 60).compactMap(\.panel).first)
        #expect(prompt.kind == .wrapUp)
        #expect(prompt.title == "距收工还有 15 分钟")
        #expect(prompt.detail == "计划收工 20:00")
        #expect(prompt.since == nil)
        #expect(prompt.actions == [])
        #expect(prompt.stakes == nil)
    }

    @Test("配速超过红线只改变菜单栏，开工与暂停浮窗不受影响", arguments: [false, true])
    func criticalPaceOnlyAffectsMenuBar(_ paused: Bool) throws {
        var rig = ReminderEngineHarness(at: "2026-11-09T10:00:00Z", paused: paused)
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 7 * 3600, endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.paceMode = .manual
        rig.snapshot.reminderPreferences.paceColorEnabled = true
        #expect(rig.evaluate().presentation.severity == .critical)
        let wait = (paused ? 10 : 30) * 60
        #expect(rig.advance(wait - 1).last?.panel == nil)
        let prompt = try #require(rig.advance(1).last?.panel)
        #expect(prompt.stakes == (paused ? "今日目标还差6时50分 · 距收工9时50分" : nil))
        rig.snapshot.reminderPreferences.paceColorEnabled = false
        let output = rig.evaluate()
        #expect(output.presentation.severity == .normal)
        #expect(output.panel == nil && output.withdrawIDs.isEmpty)
    }

    @Test("恢复与结束只在快照提交后撤回，失败不记执行")
    func actionWaitsForCommit() throws {
        for action in [ReminderAction.resume, .end] {
            var rig = ReminderEngineHarness()
            rig.evaluate()
            let prompt = try #require(rig.advance(600).compactMap(\.panel).first)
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
        let prompt = try #require(rig.advance(1800).compactMap(\.panel).first)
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


    @Test("睡眠跳时与时钟回拨不补算未知的在场时间")
    func clockDiscontinuities() {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        rig.advance(540)
        rig.now = rig.now.addingTimeInterval(3600)
        #expect(rig.evaluate().panel == nil)
        #expect(rig.advance(60).last?.panel != nil)
        rig.now = rig.now.addingTimeInterval(-3600)
        #expect(rig.evaluate().panel == nil)
    }

    @Test("缩短阈值后立即提示，同一时刻重复求值不会重复弹")
    func repeatedTimestampDoesNotDuplicate() {
        var rig = ReminderEngineHarness()
        rig.snapshot.reminderPreferences.pauseReminderMinutes = 60
        rig.evaluate()
        rig.advance(30 * 60)
        rig.snapshot.reminderPreferences.pauseReminderMinutes = 1
        #expect(rig.evaluate().panel != nil)
        for _ in 0..<10 { #expect(rig.evaluate().panel == nil) }
    }

    @Test("已弹窗后收到回溯离开，回归仍保留原浮窗")
    func retrospectiveAwayAfterPanel() throws {
        var rig = ReminderEngineHarness()
        let start = rig.now
        rig.evaluate()
        let panel = try #require(rig.advance(600).last?.panel)
        rig.presence(.away, at: start.addingTimeInterval(8 * 60))
        #expect(rig.evaluate().withdrawIDs.isEmpty)
        rig.advance(120)
        rig.presence(.present)
        #expect(rig.evaluate().panel?.id == panel.id)
        #expect(rig.advance(1200).compactMap(\.panel).allSatisfy { $0.id == panel.id })
    }

    @Test("已经观察到贡献，当天删除记录也不重新开工")
    func observedContributionEndsStartForDay() {
        var rig = ReminderEngineHarness(paused: false)
        rig.snapshot.sessions = [endedSession(start: rig.now.addingTimeInterval(-600), end: rig.now)]
        rig.evaluate()
        rig.snapshot.sessions.removeAll()
        rig.evaluate()
        #expect(rig.advance(3600).compactMap(\.panel).isEmpty)
    }
}
