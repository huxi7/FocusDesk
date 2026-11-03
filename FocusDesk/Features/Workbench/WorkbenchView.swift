/**
 * [INPUT]: 依赖共享导航、控制器、功能页面与 WindowAttachment。
 * [OUTPUT]: 提供主导航、固定底部设置和统一设计系统的工作台。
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
        .groupBoxStyle(FocusGroupBoxStyle())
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
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button { navigation.showSettings() } label: {
                Label("设置", systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, FocusDesign.Space.row)
                    .padding(.vertical, FocusDesign.Space.control)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(navigation.page == .settings ? .primary : .secondary)
            .background {
                if navigation.page == .settings {
                    RoundedRectangle(cornerRadius: 8).fill(.selection)
                }
            }
            .accessibilityAddTraits(navigation.page == .settings ? [.isSelected] : [])
            .accessibilityIdentifier("workbench.settings")
            .padding(.horizontal, FocusDesign.Space.control)
            .padding(.top, FocusDesign.Space.section)
            .padding(.bottom, FocusDesign.Space.row)
        }
        .navigationSplitViewColumnWidth(min: 140, ideal: 160, max: 200)
    }
}
