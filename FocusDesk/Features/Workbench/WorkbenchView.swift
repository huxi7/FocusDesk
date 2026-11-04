/**
 * [INPUT]: 依赖共享导航、控制器、功能页面与 WindowAttachment。
 * [OUTPUT]: 提供业务导航、开发预览入口与统一附属编辑弹层。
 * [POS]: 唯一普通窗口；根视图统一灰卡分组样式；预览数据与业务数据分离，编辑期间保留当前页面。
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
            VStack(spacing: 0) {
                if let notice = navigation.notice {
                    HStack(spacing: FocusDesign.Space.control) {
                        Label(notice, systemImage: "square.and.pencil")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("关闭", systemImage: "xmark") { navigation.notice = nil }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                    .padding(FocusDesign.Space.row)
                    .accessibilityIdentifier("workbench.navigationNotice")
                }
                pageContent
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
        .onChange(of: navigation.isPresentingEditor) { _, presented in
            if !presented { navigation.notice = nil }
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch navigation.page {
        case .overview, .records:
            HistoryView(controller: controller, navigation: navigation)
        case .plan:
            PlanView(controller: controller, plan: plan, navigation: navigation)
        case .settings:
            SettingsView(controller: controller, backup: backup, navigation: navigation)
        case .preview:
            if navigation.canShowPreview {
                InterfacePreviewView(onPresentationChange: { navigation.isPagePresenting = $0 })
            }
        }
    }

    private var sidebar: some View {
        List(selection: $navigation.page) {
            Label("概览", systemImage: "chart.bar.xaxis")
                .tag(WorkbenchPage.overview).accessibilityIdentifier("review.overview")
            Label("记录", systemImage: "clock")
                .tag(WorkbenchPage.records).accessibilityIdentifier("review.records")
            Label("计划", systemImage: "calendar")
                .tag(WorkbenchPage.plan).accessibilityIdentifier("workbench.plan")
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: FocusDesign.Space.tight) {
                if navigation.canShowPreview {
                    sidebarButton(.preview, image: "square.grid.2x2")
                        .accessibilityIdentifier("workbench.preview")
                }
                sidebarButton(.settings, image: "gearshape")
                    .accessibilityIdentifier("workbench.settings")
            }
            .padding(.horizontal, FocusDesign.Space.control)
            .padding(.top, FocusDesign.Space.section)
            .padding(.bottom, FocusDesign.Space.row)
        }
        .navigationSplitViewColumnWidth(min: 140, ideal: 160, max: 200)
    }

    private func sidebarButton(_ page: WorkbenchPage, image: String) -> some View {
        Button { navigation.page = page } label: {
            Label(page.rawValue, systemImage: image)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, FocusDesign.Space.row)
                .padding(.vertical, FocusDesign.Space.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(navigation.page == page ? .primary : .secondary)
        .background {
            if navigation.page == page {
                RoundedRectangle(cornerRadius: 8).fill(.selection)
            }
        }
        .accessibilityAddTraits(navigation.page == page ? [.isSelected] : [])
    }
}
