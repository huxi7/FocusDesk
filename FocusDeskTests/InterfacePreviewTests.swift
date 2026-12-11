/**
 * [INPUT]: 依赖开发身份、工作台导航与内存预览工作区。
 * [OUTPUT]: 验证正式版入口隔离、示例保存隔离与编辑保护。
 * [POS]: 防止开发工具暴露到日常导航或把示例提交到其他工作区。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("开发界面预览")
@MainActor
struct InterfacePreviewTests {
    @Test("对外发布开关关闭时拒绝预览入口，自用开关或隔离身份在同一导航中打开")
    func identityGate() {
        let stripped = WorkbenchNavigation(identity: .production, infoPlistFlag: false)
        #expect(!stripped.canShowPreview)
        stripped.showPreview()
        #expect(stripped.page == .overview)
        stripped.page = .preview
        #expect(stripped.page == .overview)

        let defaultProduction = WorkbenchNavigation(identity: .production)
        #expect(!defaultProduction.canShowPreview)

        let personalSingleApp = WorkbenchNavigation(identity: .production, infoPlistFlag: true)
        #expect(personalSingleApp.canShowPreview)
        personalSingleApp.showPreview()
        #expect(personalSingleApp.page == .preview)

        let development = WorkbenchNavigation(identity: .development)
        #expect(development.canShowPreview)
        development.showPreview()
        #expect(development.page == .preview)
    }

    @Test("预览保存只改变所属内存工作区，重建恢复初始示例")
    func sandboxIsolation() throws {
        let first = try PreviewWorkspace()
        let other = try PreviewWorkspace()
        let originalTarget = other.controller.snapshot.dailyGoal?.targetSeconds
        try first.plan.saveGoal(DailyGoal(targetSeconds: 7200))
        #expect(first.controller.snapshot.dailyGoal?.targetSeconds == 7200)
        #expect(other.controller.snapshot.dailyGoal?.targetSeconds == originalTarget)
        let record = try #require(first.controller.snapshot.sessions.last)
        try first.controller.updateNote(id: record.id, note: "仅属于当前预览", expectedNote: record.note)
        #expect(other.controller.snapshot.sessions.allSatisfy { $0.note != "仅属于当前预览" })
        let reset = try PreviewWorkspace()
        #expect(reset.controller.snapshot.dailyGoal?.targetSeconds == originalTarget)
        #expect(reset.controller.snapshot.sessions.allSatisfy { $0.note != "仅属于当前预览" })
        #expect(first.controller.backupService == nil)
    }

    @Test("预览中的编辑保留当前页面并解释被拦截的去向")
    func editorProtection() {
        let navigation = WorkbenchNavigation(identity: .development)
        navigation.showPreview()
        navigation.isPagePresenting = true
        navigation.showSettings()
        navigation.showGoalEditor()
        #expect(navigation.page == .preview)
        #expect(navigation.planEditor == nil)
        #expect(navigation.notice != nil)
        navigation.isPagePresenting = false
        navigation.showSettings()
        #expect(navigation.page == .settings)
        #expect(navigation.notice == nil)
    }
}
