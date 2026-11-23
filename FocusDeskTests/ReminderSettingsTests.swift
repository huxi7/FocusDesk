/**
 * [INPUT]: 依赖目标草稿、SettingsForm 的偏好绑定、MenuBarPreview 的固定示例、设置源码目录与独立内存控制器。
 * [OUTPUT]: 验证目标草稿保留、偏好绑定回读、保存失败只标记所属字段、日界失败回读、菜单栏预览随偏好变化、设置模块不含分类与目标编辑。
 * [POS]: 设置与编辑语义验收；原生控件与工具栏布局另由 WorkbenchRenderingTests 验证。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("设置与目标草稿")
@MainActor
struct ReminderSettingsTests {
    @Test("缩小目标保留保底和收工，明确修正后才可保存")
    func shrinkingGoalRetainsDraft() throws {
        let rig = try TestRig()
        var draft = DailyGoalDraft(DailyGoal(targetSeconds: 14400, floorSeconds: 7200, endOfDayMinutes: 1355))
        draft.goal.targetSeconds = 3600
        #expect(draft.goal.floorSeconds == 7200)
        #expect(draft.goal.endOfDayMinutes == 1355)
        #expect(draft.validationMessage(in: rig.controller.snapshot)?.contains("保底") == true)
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        #expect(throws: FocusDeskError.self) { try plan.saveGoal(draft.value) }
        #expect(rig.controller.snapshot.dailyGoal == nil)
        draft.goal.floorSeconds = draft.goal.targetSeconds
        #expect(draft.validationMessage(in: rig.controller.snapshot) == nil)
        try plan.saveGoal(draft.value)
        #expect(rig.controller.snapshot.dailyGoal?.floorSeconds == 3600)
        #expect(rig.controller.snapshot.endOfDayMinutes == 1355)
    }

    @Test("目标关闭时保存收工，重新开启不丢字段")
    func disabledGoalRetainsFields() throws {
        let rig = try TestRig()
        try rig.controller.saveCategory(id: nil, name: "阅读")
        let category = try #require(rig.controller.snapshot.categories.first)
        var draft = DailyGoalDraft(DailyGoal(targetSeconds: 10800, categoryIDs: [category.id], floorSeconds: 2700))
        draft.goal.isEnabled = false
        draft.goal.endOfDayMinutes = 23 * 60 + 45
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        try plan.saveGoal(draft.value)
        let saved = try #require(rig.controller.snapshot.dailyGoal)
        #expect(saved.targetSeconds == 10800 && saved.floorSeconds == 2700)
        #expect(saved.categoryIDs == [category.id])
        #expect(rig.controller.snapshot.endOfDayMinutes == 1425)
        var reopened = DailyGoalDraft(saved)
        reopened.goal.isEnabled = true
        try plan.saveGoal(reopened.value)
        #expect(rig.controller.snapshot.dailyGoal?.floorSeconds == 2700)
        #expect(rig.controller.snapshot.endOfDayMinutes == 1425)
    }

    @Test("新草稿默认收工，保存失败和外部冲突保留完整草稿")
    func failedDraftSaveRetainsAllFields() throws {
        let rig = try TestRig()
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        var draft = DailyGoalDraft(nil)
        #expect(draft.goal.endOfDayMinutes == 1410)
        #expect(rig.controller.snapshot.endOfDayMinutes == 1410)
        draft.goal.targetSeconds = 5400
        draft.goal.floorSeconds = 1800
        draft.goal.endOfDayMinutes = 1320
        draft.goal.isEnabled = false
        let value = draft.value
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try plan.saveGoal(draft.value) }
        #expect(draft.value == value && draft.baseline == nil)
        #expect(rig.controller.snapshot.dailyGoal == nil)
        rig.store.failSaves = false
        try plan.saveGoal(DailyGoal())
        #expect(draft.baseline != rig.controller.snapshot.dailyGoal)
        #expect(draft.value == value)
        let reloaded = DailyGoalDraft(rig.controller.snapshot.dailyGoal)
        #expect(reloaded.baseline == rig.controller.snapshot.dailyGoal)
        #expect(reloaded.value == rig.controller.snapshot.dailyGoal)
    }

    @Test("设置绑定从当前偏好回读并保留其他字段")
    func settingsBindingsReadCurrentSnapshot() throws {
        let rig = try TestRig()
        let form = SettingsForm(controller: rig.controller)
        let title = form.preference(\.showsTitle, field: .showsTitle)
        let idle = form.preference(\.idleDisplay, field: .idleDisplay)
        title.wrappedValue = false
        idle.wrappedValue = .todayTotal
        #expect(!title.wrappedValue)
        #expect(idle.wrappedValue == .todayTotal)
        var external = rig.controller.snapshot.reminderPreferences
        external.pauseReminderMinutes = 28
        external.showsTitle = true
        try rig.controller.savePreferences(external)
        #expect(title.wrappedValue)
        idle.wrappedValue = .remaining
        #expect(rig.controller.snapshot.reminderPreferences.pauseReminderMinutes == 28)
        #expect(rig.controller.snapshot.reminderPreferences.showsTitle)
    }

    @Test("设置绑定保存失败回读真实值，重试保留其他字段")
    func failedBindingSaveReadsPersistedValue() throws {
        let rig = try TestRig()
        let form = SettingsForm(controller: rig.controller)
        let title = form.preference(\.showsTitle, field: .showsTitle)
        let pause = form.preference(\.pauseReminderMinutes, field: .pauseReminder)
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        title.wrappedValue = false
        pause.wrappedValue = 25
        #expect(title.wrappedValue && pause.wrappedValue == 10)
        #expect(rig.controller.snapshot == before && rig.store.snapshot == before)
        #expect(form.failure(.showsTitle) != nil && form.failure(.pauseReminder) != nil)
        rig.store.failSaves = false
        title.wrappedValue = false
        pause.wrappedValue = 25
        #expect(!title.wrappedValue && pause.wrappedValue == 25)
        #expect(form.failure(.showsTitle) == nil && form.failure(.pauseReminder) == nil)
        #expect(rig.controller.errorMessage == nil)
        #expect(rig.controller.snapshot == rig.store.snapshot)
    }

    // MARK: - 设置分区与行内失败

    @Test("设置页只有显示、提醒、时间、数据四个分区")
    func sectionsAreFixed() {
        #expect(SettingsSection.allCases.map(\.rawValue) == ["显示", "提醒", "时间", "数据"])
    }

    @Test("保存失败只标记所属字段；重复失败产生新失败值；重试成功后清除")
    func failureStaysOnItsField() throws {
        let rig = try TestRig()
        let form = SettingsForm(controller: rig.controller)
        let pause = form.preference(\.pauseReminderMinutes, field: .pauseReminder)
        rig.store.failSaves = true
        pause.wrappedValue = 25
        let first = try #require(form.failures[.pauseReminder])
        #expect(first.message.contains("保存失败"))
        #expect(form.failures.count == 1, "其他字段不标红")
        #expect(rig.controller.errorMessage == nil, "文案归属字段行，页面底部不重复显示")
        pause.wrappedValue = 25
        #expect(form.failures[.pauseReminder] != first, "连续失败同样驱动控件回读")
        rig.store.failSaves = false
        form.preference(\.showsTitle, field: .showsTitle).wrappedValue = false
        #expect(form.failure(.pauseReminder) != nil, "其他字段保存成功不掩盖未保存的字段")
        pause.wrappedValue = 25
        #expect(form.failures.isEmpty)
        #expect(rig.controller.snapshot.reminderPreferences.pauseReminderMinutes == 25)
        #expect(!rig.controller.snapshot.reminderPreferences.showsTitle)
        rig.store.failSaves = true
        pause.wrappedValue = 30
        form.clearFailures()
        #expect(form.failures.isEmpty, "切换分区丢弃旧分区的失败提示")
    }

    @Test("日界保存失败回读当前值并标记所属行，重试成功后清除")
    func failedDayStartReadsCurrentValue() throws {
        let rig = try TestRig()
        let form = SettingsForm(controller: rig.controller)
        let hour = form.dayStartHour
        rig.store.failSaves = true
        hour.wrappedValue = 2
        #expect(hour.wrappedValue == DayBoundary.defaultStartHour)
        #expect(form.failure(.dayStart) != nil && form.failures.count == 1)
        rig.store.failSaves = false
        hour.wrappedValue = 2
        #expect(hour.wrappedValue == 2 && rig.store.snapshot.dayStartHour == 2)
        #expect(form.failures.isEmpty)
    }

    @Test("菜单栏预览固定隐藏事项名称，仍响应暂停显示和提示样式")
    func menuBarPreviewFollowsPreferences() {
        var preferences = ReminderPreferences()
        preferences.showsTitle = true
        let initial = MenuBarPreview.presentation(preferences)
        #expect(initial.text == "暂停 05:20")
        #expect(initial.severity == .attention && initial.style == .coloredText)
        #expect(MenuBarPreview.presentation(preferences) == initial, "示例不随真实时间变化")
        preferences.showsTitle = false
        #expect(MenuBarPreview.presentation(preferences) == initial, "预览与实际菜单栏的事项显示偏好无关")
        preferences.pausedDisplay = .sessionTotal
        preferences.alertStyle = .dot
        let changed = MenuBarPreview.presentation(preferences)
        #expect(changed.text == "暂停 25:00")
        #expect(changed.severity == .attention && changed.style == .dot)
    }

    @Test("设置模块不含分类编辑与原地目标编辑")
    func settingsSourcesExcludeCategoryAndGoalEditing() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("FocusDesk/Features/Settings", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(files.contains { $0.lastPathComponent == "SettingsView.swift" })
        let removed = ["CategoryEditor", "saveCategory", "archiveCategory", "deleteCategory",
                       "DailyGoalEditor", "showGoalEditor(on:", "settings.addCategory", "settings.setupGoal"]
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for token in removed {
                #expect(!source.contains(token), "\(file.lastPathComponent) 不应再出现 \(token)")
            }
        }
    }
}
