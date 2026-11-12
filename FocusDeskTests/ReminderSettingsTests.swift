/**
 * [INPUT]: 依赖目标草稿、设置绑定与独立内存控制器。
 * [OUTPUT]: 验证保底冲突保留草稿、停用时保存收工、失败保留字段和偏好绑定回滚。
 * [POS]: 设置与编辑语义验收；原生控件布局另由 WorkbenchRenderingTests 验证。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("V4 设置与目标草稿")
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
        let settings = ReminderSettings(controller: rig.controller)
        let title = settings.preference(\.showsTitle)
        let idle = settings.preference(\.idleDisplay)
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
        let settings = ReminderSettings(controller: rig.controller)
        let title = settings.preference(\.showsTitle)
        let pause = settings.preference(\.pauseReminderMinutes)
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        title.wrappedValue = false
        pause.wrappedValue = 25
        #expect(title.wrappedValue && pause.wrappedValue == 10)
        #expect(rig.controller.snapshot == before && rig.store.snapshot == before)
        #expect(rig.controller.errorMessage != nil)
        rig.store.failSaves = false
        title.wrappedValue = false
        pause.wrappedValue = 25
        #expect(!title.wrappedValue && pause.wrappedValue == 25)
        #expect(rig.controller.errorMessage == nil)
        #expect(rig.controller.snapshot == rig.store.snapshot)
    }
}
