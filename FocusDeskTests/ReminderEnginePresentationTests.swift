/**
 * [INPUT]: 依赖 ReminderEngine、目标与时间片段的内存快照。
 * [OUTPUT]: 验证菜单栏时长、颜色、保底、提示原因以及无障碍事实。
 * [POS]: C 线呈现验收；不加载 SwiftUI，也不访问系统菜单栏。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("提醒引擎：菜单栏")
struct ReminderEnginePresentationTests {
    @Test("变色原因供浮窗与辅助功能共用，关闭配速后不残留原因")
    func presentationExplainsPace() {
        var rig = ReminderEngineHarness(at: "2026-11-09T10:00:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 7 * 3600, endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.paceMode = .manual
        rig.snapshot.reminderPreferences.paceColorEnabled = true
        let warning = rig.evaluate().presentation
        #expect(warning.severity == .critical)
        #expect(warning.hint?.contains("优先保底") == true)
        #expect(warning.accessibilityText.contains(warning.hint ?? "缺少提示"))
        rig.snapshot.reminderPreferences.paceColorEnabled = false
        let disabled = rig.evaluate().presentation
        #expect(disabled.severity == .normal)
        #expect(disabled.hint == nil)
        #expect(disabled.text == "还差7时0分")
        #expect(!disabled.accessibilityText.contains("优先保底"))
        rig.now = testDate("2026-11-09T21:00:00Z")
        #expect(rig.evaluate().presentation.hint == nil)
    }

    @Test("暂停提醒出现时菜单栏仍保持配速口径")
    func reminderHintClearsWhenResumed() {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        let output = rig.advance(10 * 60).last
        #expect(output?.panel?.kind == .pause)
        #expect(output?.presentation.hint == nil && output?.presentation.severity == .normal)
        rig.snapshot.sessions[0].status = .running
        rig.snapshot.sessions[0].segments.append(SegmentRecord(sessionID: rig.snapshot.sessions[0].id, startedAt: rig.now))
        let running = rig.evaluate().presentation
        #expect(running.severity == .normal)
        #expect(running.hint == nil)
    }

    @Test("运行标题按十个字符截断，数字用统一时钟格式且永远常色")
    func runningPresentation() {
        var rig = ReminderEngineHarness()
        rig.snapshot.sessions[0].title = "一二三四五六七八九十十一十二"
        rig.snapshot.sessions[0].status = .running
        rig.snapshot.sessions[0].segments[0].endedAt = nil
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 24 * 3600)
        rig.snapshot.reminderPreferences.paceColorEnabled = true
        let presentation = rig.evaluate().presentation
        #expect(presentation.text == "一二三四五六七八九十 10:00")
        #expect(presentation.severity == .normal)
        #expect(presentation.accessibilityText.contains("一二三四五六七八九十十一十二"))
        #expect(!presentation.text.contains("Dev"))
        rig.snapshot.reminderPreferences.showsTitle = false
        #expect(rig.evaluate().presentation.text == "10:00")
    }

    @Test("暂停墙钟不被备注更新时间重置；累计模式使用片段累计")
    func pauseOriginAndDisplay() {
        var rig = ReminderEngineHarness()
        rig.evaluate()
        rig.advance(23 * 60)
        rig.snapshot.sessions[0].updatedAt = rig.now
        rig.snapshot.sessions[0].note = "编辑备注"
        #expect(rig.evaluate().presentation.text == "英语阅读 暂停 23:00")
        rig.snapshot.reminderPreferences.pausedDisplay = .sessionTotal
        rig.snapshot.reminderPreferences.showsTitle = false
        let presentation = rig.evaluate().presentation
        #expect(presentation.text == "暂停 10:00")
        #expect(presentation.accessibilityText.contains("已暂停23分"))
        #expect(presentation.accessibilityText.contains("累计专注10分"))
    }

    @Test("恢复只显示待确认，超时不自动恢复或提醒")
    func recoveryPresentation() {
        var rig = ReminderEngineHarness()
        rig.snapshot.recovery = RecoveryRecord(lastConfirmedAt: rig.now, pendingStart: rig.now.addingTimeInterval(-60), pendingEnd: rig.now)
        #expect(rig.evaluate().presentation.text == "待确认")
        let outputs = rig.advance(3600)
        #expect(outputs.compactMap(\.panel).isEmpty)
        #expect(rig.snapshot.sessions[0].status == .paused)
    }

    @Test("手动橙线包含边界，红线包含于橙色，超过才红")
    func thresholdsAndFloor() {
        var rig = ReminderEngineHarness(at: "2026-11-09T10:00:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 4 * 3600, endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.paceMode = .manual
        rig.snapshot.reminderPreferences.paceColorEnabled = true
        #expect(rig.evaluate().presentation.severity == .attention)
        #expect(rig.evaluate().presentation.text == "还差4时0分")
        rig.snapshot.dailyGoal?.targetSeconds = 6 * 3600
        #expect(rig.evaluate().presentation.severity == .attention)
        rig.snapshot.dailyGoal?.targetSeconds = 6 * 3600 + 1
        let critical = rig.evaluate().presentation
        #expect(critical.severity == .critical)
        #expect(critical.text == "保底还差2时0分")
        #expect(!critical.accessibilityText.contains("无法完成"))
    }

    @Test("超过红线且保底达到后展示今日事实")
    func floorDoesNotHideReachableTarget() {
        var rig = ReminderEngineHarness(at: "2026-11-09T15:00:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600, endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.paceMode = .manual
        rig.snapshot.reminderPreferences.paceColorEnabled = true
        rig.snapshot.sessions = [endedSession(start: rig.now.addingTimeInterval(-7200), end: rig.now)]
        #expect(rig.evaluate().presentation.text == "今日2时0分")
        #expect(rig.evaluate().presentation.severity == .normal)
        rig.now = testDate("2026-11-09T17:00:00Z")
        #expect(rig.evaluate().presentation.text == "今日2时0分")
        #expect(rig.evaluate().presentation.severity == .normal)
    }

    @Test("关闭目标、达到目标、收工后显示今日累计")
    func goalEndStates() {
        var rig = ReminderEngineHarness(paused: false)
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 3600, floorSeconds: 1800, endOfDayMinutes: 10 * 60)
        rig.snapshot.sessions = [endedSession(start: rig.now.addingTimeInterval(-3600), end: rig.now)]
        #expect(rig.evaluate().presentation.text == "今日1时0分")
        rig.snapshot.dailyGoal?.targetSeconds = 7200
        rig.snapshot.dailyGoal?.isEnabled = false
        #expect(rig.evaluate().presentation.text == "今日1时0分")
        rig.snapshot.dailyGoal?.isEnabled = true
        rig.now = testDate("2026-11-09T10:00:00Z")
        #expect(rig.evaluate().presentation.text == "今日1时0分")
        #expect(rig.evaluate().presentation.severity == .normal)
    }

    @Test("今日模式保持累计和配速颜色，空白未设目标显示 FocusDesk")
    func todayModeAndEmpty() {
        var rig = ReminderEngineHarness(paused: false)
        #expect(rig.evaluate().presentation.text == "FocusDesk")
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 24 * 3600)
        rig.snapshot.reminderPreferences.paceColorEnabled = true
        rig.snapshot.reminderPreferences.idleDisplay = .todayTotal
        rig.snapshot.reminderPreferences.alertStyle = .dot
        let presentation = rig.evaluate().presentation
        #expect(presentation.text == "今日0秒")
        #expect(presentation.severity == .critical)
        #expect(presentation.style == .dot)
    }

    @Test("目标分类决定剩余，今日模式仍累计全部分类")
    func categoryScope() {
        var rig = ReminderEngineHarness(paused: false)
        let selected = UUID()
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600, categoryIDs: [selected])
        rig.snapshot.sessions = [
            endedSession(start: rig.now.addingTimeInterval(-7200), end: rig.now.addingTimeInterval(-3600), categoryID: selected),
            endedSession(start: rig.now.addingTimeInterval(-3600), end: rig.now)
        ]
        #expect(rig.evaluate().presentation.text == "还差5时0分")
        rig.snapshot.reminderPreferences.idleDisplay = .todayTotal
        #expect(rig.evaluate().presentation.text == "今日2时0分")
    }

    @Test("配速按分钟更新，计划修改立即失效")
    func paceMinuteCadence() {
        var rig = ReminderEngineHarness(at: "2026-11-09T10:00:00Z", paused: false)
        rig.snapshot.dailyGoal = DailyGoal(targetSeconds: 6 * 3600, endOfDayMinutes: 20 * 60)
        rig.snapshot.reminderPreferences.paceMode = .manual
        rig.snapshot.reminderPreferences.paceColorEnabled = true
        #expect(rig.evaluate().presentation.severity == .attention)
        #expect(rig.advance(1).last?.presentation.severity == .attention)
        #expect(rig.advance(59).last?.presentation.severity == .critical)
        rig.snapshot.dailyGoal?.targetSeconds = 3600
        #expect(rig.evaluate().presentation.severity == .normal)
    }
}
