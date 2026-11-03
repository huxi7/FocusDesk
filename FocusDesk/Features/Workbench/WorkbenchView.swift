/**
 * [INPUT]: 依赖共享导航、控制器、功能页面与 WindowAttachment。
 * [OUTPUT]: 提供连续侧栏、无底色工具栏和计划编辑弹层。
 * [POS]: 浮窗只请求定位；此容器拥有稳定的导航与编辑呈现生命周期。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct WorkbenchView: View {
    @Bindable var controller: SessionController
    let plan: FocusPlanController
    @Bindable var backup: BackupService
    @Bindable var navigation: WorkbenchNavigation

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            switch navigation.page {
            case .overview, .records:
                HistoryView(controller: controller, navigation: navigation)
            case .plan:
                PlanView(controller: controller, plan: plan, navigation: navigation)
            case .settings:
                SettingsView(controller: controller, backup: backup, navigation: navigation)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle(AppIdentity.current.displayName)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background(WindowAttachment { window in
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
        })
        .frame(minWidth: 780, minHeight: 540)
        .sheet(item: $navigation.planEditor) { target in
            switch target {
            case .dailyGoal:
                DailyGoalEditor(controller: controller, plan: plan)
            case .countdown(let record):
                CountdownEditor(controller: controller, plan: plan, record: record)
            }
        }
    }

    private var sidebar: some View {
        List(selection: $navigation.page) {
            Label("概览", systemImage: "chart.bar.xaxis")
                .tag(WorkbenchPage.overview).accessibilityIdentifier("review.overview")
            Label("记录", systemImage: "list.bullet.rectangle")
                .tag(WorkbenchPage.records).accessibilityIdentifier("review.records")
            Label("计划", systemImage: "calendar")
                .tag(WorkbenchPage.plan).accessibilityIdentifier("workbench.plan")
            Label("设置", systemImage: "gearshape")
                .tag(WorkbenchPage.settings).accessibilityIdentifier("workbench.settings")
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 140, ideal: 160, max: 200)
    }
}
