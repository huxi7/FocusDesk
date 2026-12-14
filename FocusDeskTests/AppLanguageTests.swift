/**
 * [INPUT]: AppLanguage、SettingsForm、隔离语言环境、测试时钟与 SQLite。
 * [OUTPUT]: 验证系统语言匹配、切换、回滚、恢复、双语摘要和日期格式。
 * [POS]: 使用独立工作区与语言环境，计时和用户文字跨语言保持一致。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import Testing
@testable import FocusDesk

@Suite("应用语言与建议邮箱")
@MainActor
struct AppLanguageTests {
    @Test("匹配系统语言顺序，只提供简体中文与英文")
    func preferredLanguages() {
        #expect(AppLanguage.allCases.map(\.name) == ["简体中文", "English"])
        #expect(AppLanguage.preferred(in: ["ja-JP", "zh-Hant-TW", "en"]) == .chinese)
        #expect(AppLanguage.preferred(in: ["en_GB", "zh-CN"]) == .english)
        #expect(AppLanguage.preferred(in: ["de"]) == .english)
        #expect(AppLanguage.preferred(in: []) == .chinese)
    }

    @Test("计时中切换只改界面，失败保留已提交语言，隔离样本不影响全局")
    func switchWhileRunning() throws {
        try L10n.$context.withValue(LanguageContext()) {
            let rig = try TestRig()
            let form = SettingsForm(controller: rig.controller)
            L10n.context.bind(to: rig.controller.workspace)
            form.language.wrappedValue = .chinese
            try rig.controller.start(title: "整理 Notes", categoryID: nil)
            rig.clock.advance(185)
            let before = rig.controller.snapshot
            #expect(MenuBarPreview.presentation(.init(), sample: .idle).text == "还差46分")
            form.language.wrappedValue = .english
            #expect(AppLanguage.current == .english)
            #expect(rig.controller.snapshot.sessions == before.sessions)
            #expect(rig.controller.currentSession?.status == .running)
            #expect(rig.controller.snapshot.recovery?.runID == before.recovery?.runID)
            #expect(MenuBarPreview.presentation(.init(), sample: .idle).text == "46m to goal")
            #expect(SettingsSection.allCases.map(\.title) == ["Display", "Reminders", "Time", "Data"])
            #expect(FocusDeskError.noActiveSession.errorDescription == "No active session.")
            let now = rig.controller.now
            let summary = ReviewSummary.dayText(snapshot: rig.controller.snapshot, date: now, now: now)
            #expect(summary.contains("Uncategorized: 3m"))
            #expect(summary.contains("整理 Notes · 3m"))
            let sample = try PreviewWorkspace()
            SettingsForm(controller: sample.controller).language.wrappedValue = .chinese
            #expect(AppLanguage.current == .english)
            rig.store.failSaves = true
            form.language.wrappedValue = .chinese
            #expect(form.failure(.language) != nil)
            #expect(form.language.wrappedValue == .english)
            #expect(AppLanguage.current == .english)
        }
    }

    @Test("语言随 SQLite、备份和恢复往返，缺字段时按系统决定")
    func persistence() throws {
        try L10n.$context.withValue(LanguageContext()) {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("Workspace.sqlite")
            let clock = TestClock(now: Date())
            do {
                let controller = try SessionController(store: SQLiteSessionStore(url: url), clock: clock)
                SettingsForm(controller: controller).language.wrappedValue = .english
            }
            let controller = try SessionController(store: SQLiteSessionStore(url: url), clock: clock)
            L10n.context.bind(to: controller.workspace)
            #expect(AppLanguage.current == .english)
            let saved = try SnapshotCodec.encode(controller.snapshot)
            let form = SettingsForm(controller: controller)
            form.language.wrappedValue = .chinese
            #expect(AppLanguage.current == .chinese)
            try controller.replace(with: SnapshotCodec.decode(saved, now: controller.now))
            #expect(AppLanguage.current == .english)
            let legacy = try SnapshotCodec.encode(validSnapshot())
            #expect(!String(decoding: legacy, as: UTF8.self).contains("\"language\""))
            try controller.replace(with: SnapshotCodec.decode(legacy, now: controller.now))
            #expect(controller.snapshot.reminderPreferences.language == nil)
            #expect(AppLanguage.current == .system)
        }
    }

    @Test("日期、菜单、庆祝和倒计时可连续换回原文")
    func formatting() {
        L10n.$context.withValue(LanguageContext()) {
            let date = testDate("2026-11-02T07:25:00Z")
            let day = CalendarDay(year: 2026, month: 11, day: 2)
            let countdown = CountdownRecord(title: "测试", startDay: day, targetDay: day.adding(days: 1))
            let chinese = FocusPresentation.dayLabel(date, timeZone: .gmt)
            let zhDate = FocusPresentation.date(date, timeZone: .gmt)
            L10n.context.apply(.english)
            #expect(FocusPresentation.dayLabel(date, timeZone: .gmt) == "Monday, Nov 2")
            #expect(FocusPresentation.date(date, timeZone: .gmt) != zhDate)
            #expect(countdown.remainingLabel(on: day) == "1 day left")
            #expect(countdown.remainingLabel(on: day.adding(days: 2)) == "1 day ago")
            #expect(CelebrationSample.milestone.celebration(on: day).detail == "7-day streak")
            #expect(RitualWording.dateTitle(day) == "Mon, Nov 2")
            #expect(TimeMath.formatDuration(3_661) == "1h 1m")
            #expect(WorkbenchPage.settings.title == "Settings")
            #expect(AboutSettingsCard.title == "About FocusDesk")
            #expect(ReminderPresentation.wrapUp(id: UUID(), clock: "17:00", remaining: 60).title == "Wrap up in 1 min")
            L10n.context.apply(.chinese)
            #expect(FocusPresentation.dayLabel(date, timeZone: .gmt) == chinese)
            #expect(FocusPresentation.date(date, timeZone: .gmt) == zhDate)
            #expect(WorkbenchPage.settings.title == "设置")
            #expect(AboutSettingsCard.title == "关于 FocusDesk")
        }
    }
}
