/**
 * [INPUT]: 依赖 L10n、AppLanguage、共享导航、控制器、功能页面与 WindowAttachment。
 * [OUTPUT]: 提供界面区域设置、业务导航与编辑弹层；保留原生侧栏按钮，按窗口宽度选择密度。
 * [POS]: 唯一普通窗口；系统负责侧栏按钮位置与收放，页面共享编辑保护。
 *        侧栏主导航依次为概览、记录、计划、分类；分类页自己持有编辑弹层，并登记页面保护。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct WorkbenchView: View {
    @Bindable var controller: SessionController
    let plan: FocusPlanController
    @Bindable var backup: BackupService
    @Bindable var navigation: WorkbenchNavigation
    @ViewState private var compactToolbar = true
    @ViewState private var columnVisibility: NavigationSplitViewVisibility = .all

    private let maximumSidebarWidth: CGFloat = 200
    private let regularToolbarContentWidth: CGFloat = 720

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                if let notice = navigation.notice {
                    HStack(spacing: FocusDesign.Space.control) {
                        Label(notice, systemImage: "square.and.pencil")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.text("关闭", "Close"), systemImage: "xmark") { navigation.notice = nil }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                    .padding(FocusDesign.Space.row)
                    .accessibilityIdentifier("workbench.navigationNotice")
                }
                pageContent
            }
        }
        .environment(\.locale, AppLanguage.current.locale)
        .navigationSplitViewStyle(.balanced)
        .groupBoxStyle(FocusGroupBoxStyle())
        .navigationTitle(AppIdentity.current.displayName)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background(WindowAttachment { window in
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            WindowAttachment.keepSidebarInsideWindow(window)
        })
        .frame(minWidth: 780, minHeight: 540)
        .onGeometryChange(for: Bool.self) {
            $0.size.width < regularToolbarContentWidth + maximumSidebarWidth
        } action: { compactToolbar = $0 }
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
            HistoryView(controller: controller, navigation: navigation, compactToolbar: compactToolbar)
        case .plan:
            PlanView(controller: controller, plan: plan, navigation: navigation)
        case .categories:
            CategoryView(controller: controller, navigation: navigation)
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
            Label(WorkbenchPage.overview.title, systemImage: "chart.bar.xaxis")
                .tag(WorkbenchPage.overview).accessibilityIdentifier("review.overview")
            Label(WorkbenchPage.records.title, systemImage: "clock")
                .tag(WorkbenchPage.records).accessibilityIdentifier("review.records")
            Label(WorkbenchPage.plan.title, systemImage: "calendar")
                .tag(WorkbenchPage.plan).accessibilityIdentifier("workbench.plan")
            Label(WorkbenchPage.categories.title, systemImage: "tag")
                .tag(WorkbenchPage.categories).accessibilityIdentifier("workbench.categories")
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
        .navigationSplitViewColumnWidth(min: 140, ideal: 160, max: maximumSidebarWidth)
    }

    private func sidebarButton(_ page: WorkbenchPage, image: String) -> some View {
        Button { navigation.page = page } label: {
            Label(page.title, systemImage: image)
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
