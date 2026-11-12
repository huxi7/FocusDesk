/**
 * [INPUT]: 依赖 ReminderPace、ReminderEngine 与内存片段，不访问外部数据。
 * [OUTPUT]: 验证历史样本选择、分类分子、窗口、日界、防御输入及按日缓存。
 * [POS]: C 线配速契约验收。固定时间和历史比例，避免用当前系统时间。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("提醒配速")
struct ReminderPaceTests {
    private let now = testDate("2026-11-09T12:00:00Z")

    private func history(_ ratios: [Double], categoryID: UUID? = nil) -> WorkspaceSnapshot {
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 20 * 60)
        let boundary = DayBoundary(snapshot)
        let today = boundary.day(containing: now)
        for (offset, ratio) in ratios.enumerated() {
            let day = today.adding(days: -(offset + 1))
            let start = boundary.instant(hour: 8, on: day)
            snapshot.sessions.append(endedSession(start: start, end: start.addingTimeInterval(12 * 3600 * ratio), categoryID: categoryID))
        }
        return snapshot
    }

    @Test("七个合格日的中位数与最大值，不包含今天")
    func medianAndMaximum() {
        var snapshot = history([0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8])
        let start = testDate("2026-11-09T04:00:00Z")
        snapshot.sessions.append(endedSession(start: start, end: now))
        let result = ReminderPace.automaticThresholds(snapshot: snapshot, now: now)
        #expect(!result.isFallback)
        #expect(abs(result.attention - 0.5) < 0.00001)
        #expect(abs(result.critical - 0.8) < 0.00001)
    }

    @Test("偶数样本中位数取中间两项平均")
    func evenMedian() {
        let result = ReminderPace.automaticThresholds(snapshot: history([0.1, 0.2, 0.3, 0.4, 0.6, 0.7, 0.8, 0.9]), now: now)
        #expect(abs(result.attention - 0.5) < 0.00001)
        #expect(abs(result.critical - 0.9) < 0.00001)
    }

    @Test("先取最近十四记录日再筛选，不回填更早合格日")
    func filterAfterSelectingFourteen() {
        var snapshot = history(Array(repeating: 0.5, count: 21))
        for index in 0..<8 {
            let day = DayBoundary(snapshot).day(containing: snapshot.sessions[index].createdAt)
            let start = DayBoundary(snapshot).instant(hour: 15, on: day)
            snapshot.sessions[index] = endedSession(start: start, end: start.addingTimeInterval(3600))
        }
        #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: now) == .fallback)
    }

    @Test("窗口恰好六小时纳入，五小时五十九分跳过")
    func sixHourBoundary() {
        var snapshot = history(Array(repeating: 0.5, count: 7))
        for index in snapshot.sessions.indices {
            let day = DayBoundary(snapshot).day(containing: snapshot.sessions[index].createdAt)
            let start = DayBoundary(snapshot).instant(hour: 14, on: day)
            snapshot.sessions[index] = endedSession(start: start, end: start.addingTimeInterval(TimeInterval(index + 1) * 1800))
        }
        #expect(!ReminderPace.automaticThresholds(snapshot: snapshot, now: now).isFallback)
        snapshot.sessions[0].segments[0].startedAt = snapshot.sessions[0].segments[0].startedAt.addingTimeInterval(60)
        #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: now).isFallback)
    }

    @Test("分子只取目标分类，分母从全分类首次开始到收工")
    func categoryScopeAndCutoff() {
        let chosen = UUID()
        var snapshot = history(Array(repeating: 0.5, count: 7))
        snapshot.dailyGoal?.categoryIDs = [chosen]
        for (index, session) in snapshot.sessions.enumerated() {
            let start = session.createdAt.addingTimeInterval(6 * 3600)
            snapshot.sessions.append(endedSession(start: start,
                end: start.addingTimeInterval(TimeInterval(index + 1) * 3600), categoryID: chosen))
        }
        let result = ReminderPace.automaticThresholds(snapshot: snapshot, now: now)
        #expect(abs(result.attention - 1.0 / 3) < 0.00001)
        #expect(abs(result.critical - 0.5) < 0.00001)
    }

    @Test("H4 跨午夜窗口按次日收工，片段按统计日裁剪")
    func midnightCutoff() {
        var snapshot = history(Array(repeating: 0.5, count: 7))
        snapshot.dailyGoal?.endOfDayMinutes = 2 * 60
        for index in snapshot.sessions.indices {
            let day = DayBoundary(snapshot).day(containing: snapshot.sessions[index].createdAt)
            let start = DayBoundary(snapshot).instant(hour: 20, on: day)
            snapshot.sessions[index] = endedSession(start: start, end: start.addingTimeInterval(TimeInterval(index + 3) * 1800))
        }
        let result = ReminderPace.automaticThresholds(snapshot: snapshot, now: now)
        #expect(!result.isFallback)
        #expect(result.attention == 0.5 && result.critical == 0.75)
    }

    @Test("无数据、空分类、反向片段与非法时间均不产生 NaN")
    func invalidAndEmptyInputs() {
        #expect(ReminderPace.automaticThresholds(snapshot: history([]), now: now) == .fallback)
        var snapshot = history(Array(repeating: 0.5, count: 7))
        snapshot.dailyGoal?.categoryIDs = []
        let empty = ReminderPace.automaticThresholds(snapshot: snapshot, now: now)
        #expect(empty == .fallback)
        snapshot.sessions[0].segments[0].endedAt = snapshot.sessions[0].segments[0].startedAt.addingTimeInterval(-1)
        #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: now) == .fallback)
        snapshot.sessions[0].segments[0].startedAt = Date(timeIntervalSinceReferenceDate: .nan)
        #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: now) == .fallback)
        snapshot.dailyGoal?.endOfDayMinutes = 1441
        #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: now) == .fallback)
        #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: Date(timeIntervalSinceReferenceDate: .nan)) == .fallback)
    }

    @Test("引擎按统计日冻结历史，配置变化刷新；手动切回恢复自动值")
    func engineCache() {
        var snapshot = history([0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8])
        var engine = ReminderEngine(now: now)
        for second in 0..<60 {
            _ = engine.evaluate(snapshot: snapshot, now: now.addingTimeInterval(Double(second)), notificationsAvailable: false)
        }
        #expect(engine.automaticThresholdCalculationCount == 1)
        snapshot.sessions.removeAll()
        _ = engine.evaluate(snapshot: snapshot, now: now.addingTimeInterval(60), notificationsAvailable: false)
        #expect(engine.paceThresholds.attention == 0.5)
        snapshot.reminderPreferences.paceMode = .manual
        snapshot.reminderPreferences.manualAttentionPercent = 30
        snapshot.reminderPreferences.manualCriticalPercent = 70
        _ = engine.evaluate(snapshot: snapshot, now: now.addingTimeInterval(61), notificationsAvailable: false)
        #expect(engine.paceThresholds.attention == 0.3 && engine.paceThresholds.critical == 0.7)
        snapshot.reminderPreferences.paceMode = .automatic
        _ = engine.evaluate(snapshot: snapshot, now: now.addingTimeInterval(62), notificationsAvailable: false)
        #expect(engine.paceThresholds.attention == 0.5)
        snapshot.dailyGoal?.endOfDayMinutes = 21 * 60
        _ = engine.evaluate(snapshot: snapshot, now: now.addingTimeInterval(63), notificationsAvailable: false)
        #expect(engine.paceThresholds == .fallback)
        #expect(engine.automaticThresholdCalculationCount == 2)
        _ = engine.evaluate(snapshot: snapshot, now: now.addingTimeInterval(86400), notificationsAvailable: false)
        #expect(engine.automaticThresholdCalculationCount == 3)
    }

    @Test("至少三十分钟专注才合格，恰好三十分钟纳入")
    func minimumFocus() {
        var snapshot = history([0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7])
        snapshot.sessions[0].segments[0].endedAt = snapshot.sessions[0].segments[0].startedAt.addingTimeInterval(1800)
        #expect(!ReminderPace.automaticThresholds(snapshot: snapshot, now: now).isFallback)
        snapshot.sessions[0].segments[0].endedAt = snapshot.sessions[0].segments[0].startedAt.addingTimeInterval(1799)
        #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: now) == .fallback)
    }

    @Test("最近十四记录日按目标分类取样，其他分类不挤掉旧合格日")
    func categoryRecordedDays() {
        let chosen = UUID()
        var snapshot = history(Array(repeating: 0.5, count: 21))
        snapshot.dailyGoal?.categoryIDs = [chosen]
        for index in 14..<21 {
            snapshot.sessions[index].categoryID = chosen
            let ratio = Double(index - 12) / 10
            snapshot.sessions[index].segments[0].endedAt = snapshot.sessions[index].segments[0].startedAt.addingTimeInterval(12 * 3600 * ratio)
        }
        let result = ReminderPace.automaticThresholds(snapshot: snapshot, now: now)
        #expect(!result.isFallback)
        #expect(result.attention == 0.5 && result.critical == 0.8)
    }

    @Test("夏令时窗口取真实时长，春季六小时与秋季八小时均合格")
    func daylightSavingWindow() {
        for current in ["2026-03-09T12:00:00Z", "2026-11-02T12:00:00Z"] {
            let now = testDate(current)
            var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(identifier: "America/New_York")!)
            snapshot.dayStartHour = 0
            snapshot.dailyGoal = DailyGoal(endOfDayMinutes: 8 * 60)
            let boundary = DayBoundary(snapshot)
            let today = boundary.day(containing: now)
            for offset in 1...7 {
                let day = today.adding(days: -offset)
                let start = boundary.instant(hour: 1, on: day)
                let cutoff = boundary.endOfDay(day, minutes: snapshot.endOfDayMinutes)
                let ratio = Double(offset + 1) / 10
                snapshot.sessions.append(endedSession(start: start,
                    end: start.addingTimeInterval(cutoff.timeIntervalSince(start) * ratio)))
            }
            let result = ReminderPace.automaticThresholds(snapshot: snapshot, now: now)
            #expect(!result.isFallback)
            #expect(result.attention == 0.5 && result.critical == 0.8)
        }
    }

    @Test("历史修正由调用方显式失效，普通秒级求值不重复计算")
    func explicitHistoryInvalidation() {
        var snapshot = history(Array(repeating: 0.5, count: 7))
        var engine = ReminderEngine(now: now)
        _ = engine.evaluate(snapshot: snapshot, now: now, notificationsAvailable: false)
        snapshot.sessions.removeAll()
        engine.invalidateAutomaticThresholds()
        _ = engine.evaluate(snapshot: snapshot, now: now, notificationsAvailable: false)
        #expect(engine.paceThresholds == .fallback)
        #expect(engine.automaticThresholdCalculationCount == 2)
        _ = engine.evaluate(snapshot: snapshot, now: now.addingTimeInterval(1), notificationsAvailable: false)
        #expect(engine.automaticThresholdCalculationCount == 2)
    }

    @Test("当天自动分界跨重启固定，口径变化后重新计算")
    func persistentAutomaticPace() {
        var snapshot = history([0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8])
        var first = ReminderEngine(now: now)
        let saved = first.evaluate(snapshot: snapshot, now: now, notificationsAvailable: false).ledger
        #expect(saved.first?.automaticPace?.attention == 0.5)
        snapshot.sessions = []
        var restarted = ReminderEngine(now: now)
        restarted.restoreLedger(saved, snapshot: snapshot, now: now)
        _ = restarted.evaluate(snapshot: snapshot, now: now, notificationsAvailable: false)
        #expect(restarted.paceThresholds.attention == 0.5)
        #expect(restarted.automaticThresholdCalculationCount == 0)
        snapshot.dailyGoal?.endOfDayMinutes = 21 * 60
        _ = restarted.evaluate(snapshot: snapshot, now: now, notificationsAvailable: false)
        #expect(restarted.paceThresholds == .fallback)
        #expect(restarted.automaticThresholdCalculationCount == 1)
    }

    @Test("共享入口沿用当日账本分界，历史修改后设置与引擎仍一致")
    func sharedEntryUsesFixedDailyLedger() {
        var snapshot = history([0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8])
        var engine = ReminderEngine(now: now)
        snapshot.reminderLedger = engine.evaluate(snapshot: snapshot, now: now, notificationsAvailable: false).ledger
        snapshot.sessions = []
        #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: now) == engine.paceThresholds)
        #expect(engine.paceThresholds.attention == 0.5 && engine.paceThresholds.critical == 0.8)
        #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: now.addingTimeInterval(86400)) == .fallback)
        for change in 0..<4 {
            var changed = snapshot
            switch change {
            case 0: changed.timeZoneIdentifier = "Asia/Shanghai"
            case 1: changed.dayStartHour = 5
            case 2: changed.dailyGoal?.endOfDayMinutes = 21 * 60
            default: changed.dailyGoal?.categoryIDs = [UUID()]
            }
            #expect(ReminderPace.automaticThresholds(snapshot: changed, now: now) == .fallback)
        }
    }

    @Test("中位数与最大值重合采用默认分界，账本满足持久校验")
    func equalThresholdsUseFallback() throws {
        for ratio in [0.5, 1.0] {
            let snapshot = history(Array(repeating: ratio, count: 7))
            #expect(ReminderPace.automaticThresholds(snapshot: snapshot, now: now) == .fallback)
            var engine = ReminderEngine(now: now)
            let output = engine.evaluate(snapshot: snapshot, now: now, notificationsAvailable: false)
            try ReminderLedgerValidation.validate(output.ledger)
            #expect(output.ledger.first?.automaticPace?.isFallback == true)
        }
    }
}
