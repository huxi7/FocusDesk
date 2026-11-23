/**
 * [INPUT]: 依赖 FocusHistory 的逐日历史、TimeMath 的单日汇总、RitualRule 的规则与控制器的仪式账本动作。
 * [OUTPUT]: 验证逐日历史与单日汇总同口径、档位、连续天数、单日名次与概览可比目标，
 *           以及仪式到期、手动收束、达成庆祝、仪式事实与菜单栏目标进度。
 * [POS]: 正向反馈的 Domain 用例；纯派生与内存存储，不创建数据库。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("专注历史与正向反馈")
@MainActor
struct FocusHistoryTests {
    private let zone = TimeZone(secondsFromGMT: 0)!

    /// 日界 04:00、UTC。统计日 D 覆盖 D 的 04:00 至次日 04:00。
    private func snapshot(now: String, sessions: [SessionRecord] = [], categories: [CategoryRecord] = [],
                          goal: DailyGoal? = DailyGoal()) -> WorkspaceSnapshot {
        var snapshot = WorkspaceSnapshot.empty(now: testDate(now), timeZone: zone)
        snapshot.categories = categories
        snapshot.sessions = sessions
        snapshot.dailyGoal = goal
        return snapshot
    }

    private func work(_ start: String, hours: Double, category: UUID? = nil) -> SessionRecord {
        let begin = testDate(start)
        return endedSession(start: begin, end: begin.addingTimeInterval(hours * 3600), categoryID: category)
    }

    private func day(_ value: String) -> CalendarDay { try! CalendarDay(storageValue: value) }

    /// 断言右侧一律经此给出 TimeInterval。
    /// 实测：可选 TimeInterval 与“3 * 3600”这类整数算式在 #expect 中直接比较，数值相等也判为不等。
    private func hours(_ value: Double) -> TimeInterval { value * 3600 }

    // MARK: - 逐日历史

    @Test("逐日总量与目标范围投入和单日汇总同口径，跨日界片段按统计日切分")
    func historyMatchesDailySummary() {
        let now = testDate("2026-11-07T12:00:00Z")
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "blue")
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, colorToken: "purple")
        var running = SessionRecord(title: "阅读", categoryID: english.id, status: .running,
                                    createdAt: testDate("2026-11-07T10:00:00Z"), updatedAt: now)
        running.segments = [SegmentRecord(sessionID: running.id, startedAt: testDate("2026-11-07T10:00:00Z"))]
        let value = snapshot(now: "2026-11-07T12:00:00Z", sessions: [
            work("2026-11-04T09:00:00Z", hours: 2, category: math.id),
            // 跨过 11 月 6 日 04:00 的日界：前 3 小时属于 5 日，后 2 小时属于 6 日。
            work("2026-11-06T01:00:00Z", hours: 5, category: math.id),
            work("2026-11-06T12:00:00Z", hours: 1.5, category: english.id),
            work("2026-11-06T15:00:00Z", hours: 0.5),
            running
        ], categories: [math, english], goal: DailyGoal(categoryIDs: [math.id]))
        let history = FocusHistory(snapshot: value, now: now)
        let boundary = DayBoundary(value)

        #expect(history.today == day("2026-11-07"))
        #expect(Set(history.days.keys) == [day("2026-11-04"), day("2026-11-05"), day("2026-11-06"), day("2026-11-07")])
        for (key, entry) in history.days {
            let date = boundary.start(of: key)
            #expect(entry.total == TimeMath.summary(snapshot: value, on: date, now: now).total, "\(key.storageValue) 总量")
            #expect(entry.measured == value.dailyGoal!.duration(snapshot: value, on: date, now: now), "\(key.storageValue) 目标范围")
        }
        #expect(history.days[day("2026-11-05")]?.total == hours(3))
        #expect(history.days[day("2026-11-06")]?.total == hours(4))
        #expect(history.days[day("2026-11-06")]?.measured == hours(2))
        #expect(history.days[day("2026-11-07")]?.total == hours(2), "开放片段截至 now")
    }

    @Test("档位对齐保底与目标；范围外的投入记为已开始，不显示为未记录")
    func levelsFollowFloorAndTarget() {
        let yardstick = FocusYardstick(snapshot(now: "2026-11-07T12:00:00Z"))
        #expect(yardstick.floorSeconds == hours(2) && yardstick.targetSeconds == hours(6))
        #expect(yardstick.level(for: 0) == .none)
        #expect(yardstick.level(for: 3599) == .started)
        #expect(yardstick.level(for: 2 * 3600) == .floor)
        #expect(yardstick.level(for: 4 * 3600 - 1) == .floor)
        #expect(yardstick.level(for: 4 * 3600) == .near)
        #expect(yardstick.level(for: 6 * 3600) == .goal)

        let now = testDate("2026-11-07T12:00:00Z")
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now)
        let value = snapshot(now: "2026-11-07T12:00:00Z", sessions: [work("2026-11-06T09:00:00Z", hours: 7)],
                             categories: [math], goal: DailyGoal(categoryIDs: [math.id]))
        let history = FocusHistory(snapshot: value, now: now)
        #expect(history.level(of: day("2026-11-06")) == .started)
        #expect(history.level(of: day("2026-11-05")) == .none)
        #expect(!history.reachedFloor(day("2026-11-06")))

        // 没有目标时沿用默认尺子，并关闭达成反馈。
        let unset = FocusYardstick(snapshot(now: "2026-11-07T12:00:00Z", goal: nil))
        #expect(unset.targetSeconds == hours(6) && !unset.isGoalEnabled)
    }

    @Test("连续天数回溯历史；今天未达保底不算中断，空一天才重新开始")
    func streakLooksBackAndToleratesToday() {
        let earlier = [work("2026-10-28T09:00:00Z", hours: 3), work("2026-10-29T09:00:00Z", hours: 3),
                       work("2026-10-30T09:00:00Z", hours: 3), work("2026-10-31T09:00:00Z", hours: 3),
                       work("2026-11-01T09:00:00Z", hours: 1),
                       work("2026-11-04T09:00:00Z", hours: 2), work("2026-11-05T09:00:00Z", hours: 6),
                       work("2026-11-06T09:00:00Z", hours: 2.5)]
        let morning = FocusHistory(snapshot: snapshot(now: "2026-11-07T08:00:00Z", sessions: earlier),
                                   now: testDate("2026-11-07T08:00:00Z"))
        #expect(morning.streak() == 3, "今天还没开始，连续保持到昨天")

        let short = earlier + [work("2026-11-07T09:00:00Z", hours: 1)]
        #expect(FocusHistory(snapshot: snapshot(now: "2026-11-07T12:00:00Z", sessions: short),
                             now: testDate("2026-11-07T12:00:00Z")).streak() == 3)

        let reached = earlier + [work("2026-11-07T09:00:00Z", hours: 2)]
        let evening = FocusHistory(snapshot: snapshot(now: "2026-11-07T12:00:00Z", sessions: reached),
                                   now: testDate("2026-11-07T12:00:00Z"))
        #expect(evening.streak() == 4)
        #expect(evening.streak(asOf: day("2026-10-31")) == 4)
        #expect(evening.streak(asOf: day("2026-11-01")) == 4, "1 日只有 1 小时，当天还可以补上，连续保持到 31 日")
        #expect(evening.streak(asOf: day("2026-11-02")) == 0, "1 日没有达到保底，2 日回看时已经中断")

        let gap = FocusHistory(snapshot: snapshot(now: "2026-11-09T12:00:00Z", sessions: reached),
                               now: testDate("2026-11-09T12:00:00Z"))
        #expect(gap.streak() == 0, "8 日空白后重新开始")
    }

    @Test("单日名次只与此前的日子比较；并列不算超过，没有投入的日子没有名次")
    func rankComparesWithEarlierDays() {
        let value = snapshot(now: "2026-11-07T12:00:00Z", sessions: [
            work("2026-11-03T05:20:00Z", hours: 3),
            work("2026-11-04T09:00:00Z", hours: 3), work("2026-11-04T13:00:00Z", hours: 3),
            // 跨过日界的单次记录：前 2 小时属于 5 日，其余属于 6 日。
            work("2026-11-06T02:00:00Z", hours: 3.75),
            work("2026-11-06T10:00:00Z", hours: 4.25)
        ])
        let history = FocusHistory(snapshot: value, now: testDate("2026-11-07T12:00:00Z"))
        #expect(history.days[day("2026-11-06")]?.total == hours(6))
        #expect(history.rank(of: day("2026-11-06")) == 2, "6 日与 4 日同为 6 小时，并列不算超过")
        #expect(history.rank(of: day("2026-11-04")) == 1)
        #expect(history.rank(of: day("2026-11-07")) == nil)
    }

    @Test("筛选范围与目标范围相同时才给出可比目标；停用、未分类与范围不同都不给")
    func comparableTargetRequiresSameScope() {
        let now = testDate("2026-11-07T12:00:00Z")
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now)
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now)
        func target(_ goal: DailyGoal?, _ filter: ReviewFilter) -> TimeInterval? {
            FocusYardstick(snapshot(now: "2026-11-07T12:00:00Z", categories: [math, english], goal: goal)).target(matching: filter)
        }
        #expect(target(DailyGoal(), .all) == hours(6), "全部分类的目标对全部分类的柱子")
        #expect(target(DailyGoal(), .category(math.id)) == nil, "单一分类的柱子低于全部分类的目标口径")
        #expect(target(DailyGoal(), .uncategorized) == nil)
        #expect(target(DailyGoal(targetSeconds: hours(3), categoryIDs: [math.id]), .category(math.id)) == hours(3))
        #expect(target(DailyGoal(categoryIDs: [math.id]), .all) == nil, "全部分类的柱子高于单一分类的目标口径")
        #expect(target(DailyGoal(categoryIDs: [math.id]), .category(english.id)) == nil)
        #expect(target(DailyGoal(categoryIDs: [math.id, english.id]), .category(math.id)) == nil)
        #expect(target(DailyGoal(isEnabled: false), .all) == nil, "停用的目标不画线")
        #expect(target(nil, .all) == nil)
    }

    // MARK: - 日结束仪式

    @Test("仪式在收工钟点后到期；进行中的记录、已收束与没有专注的日子不触发")
    func ritualBecomesDueAfterCutoff() throws {
        let rig = try TestRig(now: testDate("2026-11-05T09:00:00Z"))
        func due() -> CalendarDay? {
            RitualRule.dueDay(snapshot: rig.controller.snapshot,
                              history: FocusHistory(snapshot: rig.controller.snapshot, now: rig.controller.now),
                              now: rig.controller.now)
        }
        func manual() -> Bool {
            RitualRule.allowsManualWrapUp(snapshot: rig.controller.snapshot,
                todayTotal: TimeMath.summary(snapshot: rig.controller.snapshot, on: rig.controller.now, now: rig.controller.now).total,
                now: rig.controller.now)
        }
        #expect(due() == nil && !manual(), "没有专注的日子不触发")

        try rig.controller.start(title: "导数", categoryID: nil)
        rig.clock.advance(3 * 3600)
        #expect(!manual(), "计时进行中不提供收束")
        try rig.controller.end()
        #expect(due() == nil, "未到收工钟点")
        #expect(manual(), "手动收束不受收工钟点限制")

        rig.clock.advance(11.5 * 3600 - 1)
        #expect(due() == nil)
        rig.clock.advance(1)
        #expect(rig.controller.now == testDate("2026-11-05T23:30:00Z"))
        #expect(due() == day("2026-11-05"))

        try rig.controller.start(title: "夜读", categoryID: nil)
        rig.clock.advance(600)
        #expect(due() == nil, "收工后继续专注时不打断")
        try rig.controller.pause()
        #expect(due() == nil, "暂停中的记录仍未结束")
        try rig.controller.end()
        #expect(due() == day("2026-11-05"))

        try rig.controller.completeRitual(for: day("2026-11-05"))
        #expect(due() == nil && !manual())
        #expect(rig.controller.snapshot.ritualState.lastRitualDay == day("2026-11-05"))
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    @Test("昨天未收束时次日补做；过了次日日界即丢弃，不堆积")
    func ritualMakeupExpiresAtNextBoundary() throws {
        let rig = try TestRig(now: testDate("2026-11-05T20:00:00Z"))
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.clock.advance(2 * 3600)
        try rig.controller.end()
        func due() -> CalendarDay? {
            RitualRule.dueDay(snapshot: rig.controller.snapshot,
                              history: FocusHistory(snapshot: rig.controller.snapshot, now: rig.controller.now),
                              now: rig.controller.now)
        }
        // 22:00 结束，电脑随后关闭；次日 09:00 回来。
        rig.clock.advance(11 * 3600)
        #expect(rig.controller.now == testDate("2026-11-06T09:00:00Z"))
        #expect(due() == day("2026-11-05"))

        // 再过一个日界：5 日的仪式过期。
        rig.clock.advance(24 * 3600)
        #expect(due() == nil)

        // 账本只前进不后退。
        try rig.controller.completeRitual(for: day("2026-11-06"))
        try rig.controller.completeRitual(for: day("2026-11-05"))
        #expect(rig.controller.snapshot.ritualState.lastRitualDay == day("2026-11-06"))
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    @Test("仪式事实陈述当天：与昨天的差、分类份额、连续与名次；没达保底时不提连续")
    func ritualSummaryStatesFacts() {
        let now = testDate("2026-11-10T23:40:00Z")
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "blue")
        var sessions = (1...8).map { work(String(format: "2026-11-%02dT09:00:00Z", $0), hours: Double($0 % 3) + 2) }
        sessions.append(work("2026-11-09T09:00:00Z", hours: 3, category: math.id))
        sessions.append(work("2026-11-10T09:00:00Z", hours: 5, category: math.id))
        sessions.append(work("2026-11-10T15:00:00Z", hours: 1.5))
        let value = snapshot(now: "2026-11-10T23:40:00Z", sessions: sessions, categories: [math])
        let history = FocusHistory(snapshot: value, now: now)
        let summary = RitualSummary(snapshot: value, history: history, day: day("2026-11-10"), now: now)

        #expect(!summary.isMakeup)
        #expect(summary.total == hours(6.5) && summary.measured == hours(6.5))
        #expect(summary.progress == 1 && summary.level == .goal)
        #expect(summary.previousTotal == hours(3))
        #expect(summary.categories.map(\.name) == ["数学", "未分类"])
        #expect(summary.categories.first?.colorToken == "blue" && summary.categories.last?.colorToken == nil)
        #expect(summary.streakDays == 10)
        #expect(summary.recordNote == .newRecord)

        let makeup = RitualSummary(snapshot: value, history: history, day: day("2026-11-09"), now: now)
        #expect(makeup.isMakeup)
        #expect(makeup.recordNote == nil, "3 小时在此前八天里排不进前三")

        // 历史不足七天时不宣布纪录；没达保底时不提连续。
        let short = snapshot(now: "2026-11-10T23:40:00Z", sessions: [work("2026-11-09T09:00:00Z", hours: 1),
                                                                    work("2026-11-10T09:00:00Z", hours: 1.5)],
                             goal: nil)
        let quiet = RitualSummary(snapshot: short, history: FocusHistory(snapshot: short, now: now),
                                  day: day("2026-11-10"), now: now)
        #expect(quiet.recordNote == nil && quiet.streakDays == nil && quiet.progress == nil)
        #expect(quiet.level == .started && quiet.previousTotal == hours(1))
    }

    // MARK: - 达成庆祝

    @Test("目标跨过百分之百时庆祝一次；首次达成与连续里程碑使用更重的表达")
    func celebrationFiresOncePerDay() throws {
        let rig = try TestRig(now: testDate("2026-11-05T09:00:00Z"))
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        func celebration() -> Celebration? {
            RitualRule.celebration(snapshot: rig.controller.snapshot,
                                   history: FocusHistory(snapshot: rig.controller.snapshot, now: rig.controller.now),
                                   now: rig.controller.now)
        }
        #expect(!RitualRule.awaitsCelebration(snapshot: rig.controller.snapshot, now: rig.controller.now), "没有目标")
        try plan.saveGoal(DailyGoal(targetSeconds: 3600, floorSeconds: 1800))
        #expect(RitualRule.awaitsCelebration(snapshot: rig.controller.snapshot, now: rig.controller.now))

        try rig.controller.start(title: "导数", categoryID: nil)
        rig.clock.advance(3599)
        #expect(celebration() == nil)
        rig.clock.advance(1)
        let first = try #require(celebration())
        #expect(first.day == day("2026-11-05") && first.streakDays == 1)
        #expect(first.isFirstAchievement)
        #expect(first.detail == "第一次达成每日目标")

        try rig.controller.markCelebrated(first.day)
        #expect(celebration() == nil, "同一统计日只庆祝一次")
        #expect(!RitualRule.awaitsCelebration(snapshot: rig.controller.snapshot, now: rig.controller.now))
        try rig.controller.end()

        // 次日再次达成：不是首次，日常文案，没有副文案。
        rig.clock.advance(24 * 3600)
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.clock.advance(3600)
        let second = try #require(celebration())
        #expect(second.streakDays == 2 && !second.isFirstAchievement)
        #expect(second.detail == nil)
        try rig.controller.end()

        var goal = try #require(rig.controller.snapshot.dailyGoal)
        goal.isEnabled = false
        try plan.saveGoal(goal)
        #expect(celebration() == nil, "目标停用后不庆祝")
        #expect(Celebration(day: day("2026-11-12"), streakDays: 7, isFirstAchievement: false).detail == "连续第 7 天")
        #expect(Celebration(day: day("2026-11-12"), streakDays: 8, isFirstAchievement: false).detail == nil)
    }

    // MARK: - 菜单栏目标进度

    @Test("菜单栏呈现值携带目标进度；目标停用或未设置时为空")
    func menuPresentationCarriesGoalProgress() {
        func presentation(_ value: WorkspaceSnapshot, at now: String) -> MenuBarPresentation {
            let date = testDate(now)
            let boundary = DayBoundary(value)
            return ReminderPresentation.menu(snapshot: value, facts: ReminderDayFacts(snapshot: value, now: date), now: date,
                cutoff: boundary.endOfDay(boundary.day(containing: date), minutes: value.endOfDayMinutes),
                thresholds: .fallback, reminderSeverity: .normal)
        }
        let sessions = [work("2026-11-07T09:00:00Z", hours: 1.5)]
        let half = snapshot(now: "2026-11-07T12:00:00Z", sessions: sessions)
        #expect(presentation(half, at: "2026-11-07T12:00:00Z").goalProgress == 0.25)

        let done = snapshot(now: "2026-11-07T22:00:00Z", sessions: [work("2026-11-07T09:00:00Z", hours: 7)])
        #expect(presentation(done, at: "2026-11-07T22:00:00Z").goalProgress == 1)

        #expect(presentation(snapshot(now: "2026-11-07T12:00:00Z", sessions: sessions, goal: nil),
                             at: "2026-11-07T12:00:00Z").goalProgress == nil)
        #expect(presentation(snapshot(now: "2026-11-07T12:00:00Z", sessions: sessions,
                                      goal: DailyGoal(isEnabled: false)), at: "2026-11-07T12:00:00Z").goalProgress == nil)
    }

    // MARK: - 规模

    @Test("一年规模的历史单遍派生")
    func yearScaleDerivation() {
        let now = testDate("2026-11-07T12:00:00Z")
        let sessions = (0..<365).flatMap { offset in
            (0..<4).map { slot in
                let start = now.addingTimeInterval(-Double(offset + 1) * 86_400 + Double(slot) * 7_200)
                return endedSession(start: start, end: start.addingTimeInterval(3_000))
            }
        }
        let value = snapshot(now: "2026-11-07T12:00:00Z", sessions: sessions)
        let history = FocusHistory(snapshot: value, now: now)
        #expect(history.days.values.reduce(0) { $0 + $1.total } == Double(sessions.count) * 3_000)
        let samples = (0..<5).map { _ in measureMilliseconds { _ = FocusHistory(snapshot: value, now: now).streak() } }
        reportPerformance("FocusHistory 一年 1460 条记录", samples: samples)
    }
}
