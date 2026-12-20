/**
 * [INPUT]: 依赖可控时钟、当日汇总、计划控制器、统计日界与 GoalPauseWindow。
 * [OUTPUT]: 验证交错提交、目标范围、暂停余量、日期边界和备份兼容。
 * [POS]: 独立工作区检验计划语义。隔离语言环境检验目标行文案。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("目标、倒计时与回顾")
@MainActor
struct FocusPlanTests {
    @Test("计划修改与计时交错提交始终保留最新记录")
    func sharedCommitRetainsBothModules() throws {
        let rig = try TestRig()
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        let date = CalendarDay(rig.clock.read().wall, timeZone: TimeZone(secondsFromGMT: 0)!)
        let countdown = CountdownRecord(title: "考试", startDay: date, targetDay: CalendarDay(year: 2026, month: 12, day: 12))
        try rig.controller.start(title: "数学", categoryID: nil)
        rig.clock.advance(60)
        try plan.saveCountdown(countdown)
        try rig.controller.checkpoint()
        try plan.saveGoal(DailyGoal(targetSeconds: 3600))
        rig.clock.advance(60)
        try rig.controller.switchSession(title: "英语", categoryID: nil)
        try plan.togglePin(countdown)
        #expect(rig.controller.snapshot.sessions.count == 2)
        #expect(rig.controller.currentSession?.title == "英语")
        #expect(rig.controller.snapshot.dailyGoal?.targetSeconds == 3600)
        #expect(rig.controller.snapshot.countdowns.first?.isPinned == false)
        #expect(rig.store.snapshot == rig.controller.snapshot)
        #expect(TimeMath.duration(of: rig.controller.snapshot.sessions[0], at: rig.controller.now) == 120)
    }

    @Test("计划保存失败不发布状态，重试保留当前计时")
    func failedPlanSaveIsAtomic() throws {
        let rig = try TestRig()
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        try rig.controller.start(title: "正在专注", categoryID: nil)
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try plan.saveGoal(DailyGoal()) }
        #expect(rig.controller.snapshot == before)
        rig.store.failSaves = false
        try plan.saveGoal(DailyGoal())
        #expect(rig.controller.currentSession?.status == .running)
        #expect(rig.controller.snapshot.dailyGoal != nil)
    }

    @Test("倒计时按日历天计算，跨夏令时仍为一天")
    func calendarDaysDoNotUseElapsedSeconds() {
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        let start = CalendarDay(testDate("2026-03-08T08:00:00Z"), timeZone: zone)
        let end = CalendarDay(testDate("2026-03-09T07:00:00Z"), timeZone: zone)
        let record = CountdownRecord(title: "截止", startDay: start, targetDay: end)
        #expect(start.days(until: end) == 1)
        #expect(record.remainingDays(on: start) == 1)
        #expect(record.elapsedProgress(on: start) == 0)
        #expect(record.elapsedProgress(on: end) == 1)
        #expect(record.remainingDays(on: CalendarDay(year: 2026, month: 3, day: 10)) == -1)
    }

    @Test("同日目标、尚未开始和闰日均保持确定进度")
    func calendarBoundaryProgress() {
        let day = CalendarDay(year: 2028, month: 2, day: 29)
        #expect(day.isValid)
        #expect(!CalendarDay(year: 2026, month: 2, day: 29).isValid)
        #expect(!CalendarDay(year: 2026, month: 13, day: 1).isValid)
        let record = CountdownRecord(title: "当天", startDay: day, targetDay: day)
        #expect(record.elapsedProgress(on: day) == 1)
        #expect(record.elapsedProgress(on: CalendarDay(year: 2028, month: 2, day: 28)) == 0)
        #expect(record.remainingLabel(on: day) == "就是今天")
    }

    @Test("每日目标只统计选定分类的当日交集，超额不截断时长")
    func selectedCategoryGoalKeepsTimeFacts() {
        let now = testDate("2026-11-02T12:00:00Z")
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now)
        let coding = CategoryRecord(name: "开发", createdAt: now, updatedAt: now)
        let sessions = [
            endedSession(start: testDate("2026-11-01T23:30:00Z"), end: testDate("2026-11-02T01:00:00Z"), categoryID: math.id),
            endedSession(start: testDate("2026-11-02T02:00:00Z"), end: testDate("2026-11-02T03:00:00Z"), categoryID: coding.id)
        ]
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", dayStartHour: 0, categories: [math, coding], sessions: sessions)
        let goal = DailyGoal(targetSeconds: 1800, categoryIDs: [math.id])
        let duration = goal.duration(snapshot: snapshot, on: now, now: now)
        #expect(duration == 3600)
        #expect(goal.progress(for: duration) == 1)
        #expect(DailyGoal().duration(snapshot: snapshot, on: now, now: now) == 7200)
    }

    @Test("暂停余量按完整目标向下取分，缺口向上取分，收工后立即失效")
    func pauseBalanceRoundsConservatively() throws {
        let boundary = DayBoundary(timeZone: .gmt, startHour: 4)
        let now = testDate("2026-11-02T20:00:00Z")
        let goal = DailyGoal(targetSeconds: 3 * 3600, endOfDayMinutes: 22 * 60)
        let window = try #require(GoalPauseWindow(goal: goal, counted: 90 * 60, now: now, boundary: boundary))
        let latestStart = now.addingTimeInterval(30 * 60)
        #expect(window.latestStart == latestStart)
        #expect(window.balance(at: now) == .rest(minutes: 30))
        #expect(window.balance(at: now.addingTimeInterval(0.5)) == .rest(minutes: 29))
        #expect(window.balance(at: latestStart.addingTimeInterval(-0.5)) == .rest(minutes: 0))
        #expect(window.balance(at: latestStart) == .justEnough)
        #expect(window.balance(at: latestStart.addingTimeInterval(0.5)) == .shortfall(minutes: 1))
        #expect(window.balance(at: latestStart.addingTimeInterval(60)) == .shortfall(minutes: 1))
        #expect(window.balance(at: latestStart.addingTimeInterval(60.5)) == .shortfall(minutes: 2))
        #expect(window.balance(at: testDate("2026-11-02T22:00:00Z")) == nil)
    }

    @Test("停用、达标、异常投入或已收工时没有暂停余量")
    func pauseBalanceEligibility() {
        let boundary = DayBoundary(timeZone: .gmt, startHour: 4)
        let now = testDate("2026-11-02T20:00:00Z")
        var goal = DailyGoal(targetSeconds: 3600, endOfDayMinutes: 21 * 60)
        for counted in [-1.0, TimeInterval.nan, 3600, 3601] {
            #expect(GoalPauseWindow(goal: goal, counted: counted, now: now, boundary: boundary) == nil)
        }
        let cutoff = now.addingTimeInterval(3600)
        #expect(GoalPauseWindow(goal: goal, counted: 0, now: cutoff, boundary: boundary) == nil)
        #expect(GoalPauseWindow(goal: goal, counted: 0, now: cutoff.addingTimeInterval(1), boundary: boundary) == nil)
        goal.isEnabled = false
        #expect(GoalPauseWindow(goal: goal, counted: 0, now: now, boundary: boundary) == nil)
    }

    @Test("凌晨收工归属前一统计日，夏令时缺口按真实时长计算")
    func pauseBalanceUsesStatisticalDay() {
        let boundary = DayBoundary(timeZone: TimeZone(identifier: "America/Los_Angeles")!, startHour: 4)
        let goal = DailyGoal(targetSeconds: 3600, endOfDayMinutes: 3 * 60 + 30)
        // 当地 23:30 至次日 03:30 跨过跳时，只有三小时。
        let evening = testDate("2026-03-08T07:30:00Z")
        let morning = testDate("2026-03-08T09:30:00Z")
        let window = GoalPauseWindow(goal: goal, counted: 0, now: evening, boundary: boundary)
        #expect(window?.balance(at: evening) == .rest(minutes: 120))
        #expect(window?.balance(at: morning) == .justEnough)
        let reopened = GoalPauseWindow(goal: goal, counted: 0, now: morning, boundary: boundary)
        #expect(reopened?.latestStart == morning)
        #expect(reopened?.cutoff == window?.cutoff)
    }

    @Test("浮窗今日总量包含未分类记录，休息余量只计目标分类")
    func pauseBalanceUsesOnlyGoalCategories() throws {
        let rig = try TestRig(now: testDate("2026-11-02T19:00:00Z"))
        let controller = rig.controller
        try controller.saveCategory(id: nil, name: "数学")
        let math = try #require(controller.snapshot.categories.first)
        let goal = DailyGoal(targetSeconds: 3600, categoryIDs: [math.id], endOfDayMinutes: 21 * 60)
        let plan = FocusPlanController(workspace: controller.workspace, now: { controller.now })
        try plan.saveGoal(goal)
        try controller.start(title: "导数", categoryID: math.id)
        rig.clock.advance(1800)
        try controller.switchSession(title: "整理", categoryID: nil)
        rig.clock.advance(1800)
        try controller.pause()
        let now = controller.now
        let totals = controller.todayTotals(at: now)
        #expect(totals.today == 3600)
        #expect(totals.goal == 1800)
        let window = GoalPauseWindow(goal: goal, counted: totals.goal, now: now, boundary: DayBoundary(controller.snapshot))
        #expect(window?.balance(at: now) == .rest(minutes: 30))
    }

    @Test("目标行随界面切换语言，悬停说明包含最晚开始时刻和目标范围条件")
    func localizedPauseBalance() throws {
        let now = testDate("2026-11-02T20:00:00Z")
        let boundary = DayBoundary(timeZone: .gmt, startHour: 4)
        let goal = DailyGoal(targetSeconds: 1800, endOfDayMinutes: 21 * 60)
        let window = try #require(GoalPauseWindow(goal: goal, counted: 0, now: now, boundary: boundary))
        L10n.$context.withValue(LanguageContext()) {
            #expect(window.balance(at: now)?.label == "可休息 30 分钟")
            #expect(GoalPauseWindow.Balance.rest(minutes: 0).label.contains("不到 1 分钟"))
            #expect(window.explanation(timeZone: .gmt).contains("20:30"))
            #expect(window.explanation(timeZone: .gmt).contains("全程计入目标"))
            L10n.context.apply(.english)
            #expect(window.balance(at: now)?.label == "30 min for a break")
            #expect(GoalPauseWindow.Balance.shortfall(minutes: 5).label == "5 min short at wrap-up")
            #expect(window.explanation(timeZone: .gmt).contains("counts toward your goal"))
        }
    }

    @Test("第三条置顶被拒绝；归档后可再置顶，恢复默认不置顶")
    func pinLimitAndArchive() throws {
        let rig = try TestRig()
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        let date = CalendarDay(year: 2026, month: 11, day: 2)
        let first = CountdownRecord(title: "A", startDay: date, targetDay: date)
        let second = CountdownRecord(title: "B", startDay: date, targetDay: date)
        let third = CountdownRecord(title: "C", startDay: date, targetDay: date)
        try plan.saveCountdown(first)
        try plan.saveCountdown(second)
        #expect(throws: FocusDeskError.self) { try plan.saveCountdown(third) }
        #expect(rig.controller.snapshot.countdowns.count == 2)
        try plan.toggleArchive(first)
        try plan.saveCountdown(third)
        try plan.toggleArchive(first)
        #expect(rig.controller.snapshot.countdowns[0].isArchived == false)
        #expect(rig.controller.snapshot.countdowns[0].isPinned == false)
    }

    @Test("V1 JSON 读取为当前版本，旧片段和备注完整保留，日界取默认值")
    func legacyBackupDecodes() throws {
        let now = testDate("2026-11-02T12:00:00Z")
        let expected = validSnapshot(now: now)
        let data = try SnapshotCodec.encode(expected)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["schemaVersion"] = 1
        object.removeValue(forKey: "countdowns")
        object.removeValue(forKey: "dailyGoal")
        let decoded = try SnapshotCodec.decode(JSONSerialization.data(withJSONObject: object), now: now)
        #expect(decoded.schemaVersion == WorkspaceSnapshot.currentVersion)
        #expect(decoded.dayStartHour == DayBoundary.defaultStartHour)
        #expect(decoded.sessions == expected.sessions)
        #expect(decoded.categories == expected.categories)
        #expect(decoded.countdowns.isEmpty)
        #expect(decoded.dailyGoal == nil)
    }

    @Test("七日回顾在固定时区从周一开始，未来日期单独标识")
    func weeklyDatesAndTotals() {
        let now = testDate("2026-11-02T12:00:00Z")
        let snapshot = validSnapshot(now: now)
        let summary = ReviewSummary(snapshot: snapshot, period: .thisWeek, filter: .all, now: now)
        #expect(summary.days.count == 7)
        #expect(summary.days.filter(\.isFuture).count == 6)
        #expect(summary.total == 1800)
        let zone = TimeZone(identifier: snapshot.timeZoneIdentifier)!
        #expect(CalendarDay(summary.days[0].date, timeZone: zone).storageValue == "2026-11-02")
        let previous = ReviewSummary(snapshot: snapshot, period: .lastWeek, filter: .all, now: now)
        #expect(previous.total == 0)
        #expect(previous.days.filter { $0.isFuture }.isEmpty)
        #expect(CalendarDay(previous.days[0].date, timeZone: zone).storageValue == "2026-10-26")
    }

    @Test("摘要按筛选导出分类、事项和自写备注")
    func summaryContainsOnlySelectedFacts() {
        let now = testDate("2026-11-02T12:00:00Z")
        var snapshot = validSnapshot(now: now)
        snapshot.sessions[0].note = "下次继续第 8 页"
        let text = ReviewSummary.dayText(snapshot: snapshot, date: now, now: now, filter: .category(snapshot.categories[0].id))
        #expect(text.contains("2026-11-02"))
        #expect(text.contains("数学：30分"))
        #expect(text.contains("下次继续第 8 页"))
        let empty = ReviewSummary.dayText(snapshot: snapshot, date: now, now: now, filter: .uncategorized)
        #expect(!empty.contains("导数练习"))
    }


}
