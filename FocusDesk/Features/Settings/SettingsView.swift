/**
 * [INPUT]: 依赖 L10n、四个分区视图、SettingsForm、BackupTransfer、ImportReview、工作台导航与 LoginItemSetting。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供设置分区 SettingsSection 与设置页 SettingsView：工具栏分段控件切换显示、提醒、时间、数据。
 * [POS]: 工作台的设置页外壳。只持有当前分区、保存入口与备份动作；字段由各分区视图呈现。
 *        每个分区是独立滚动页。切换分区清除行内失败；导入确认期间锁定工作台页面。
 *        登录项状态在页面出现和应用激活时从系统回读。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case display = "显示", reminders = "提醒", time = "时间", data = "数据"

    var title: String {
        switch self {
        case .display: L10n.text(rawValue, "Display")
        case .reminders: L10n.text(rawValue, "Reminders")
        case .time: L10n.text(rawValue, "Time")
        case .data: L10n.text(rawValue, "Data")
        }
    }
    var id: Self { self }
}

struct SettingsView: View {
    @Bindable var controller: SessionController
    @Bindable var backup: BackupService
    @Bindable var navigation: WorkbenchNavigation
    private let loginItem: LoginItemSetting
    @ViewState private var section: SettingsSection
    @ViewState private var form: SettingsForm
    @ViewState private var transfer: BackupTransfer

    init(controller: SessionController, backup: BackupService, navigation: WorkbenchNavigation,
         loginItem: LoginItemSetting = .shared, section: SettingsSection = .display) {
        self.controller = controller
        self.backup = backup
        self.navigation = navigation
        self.loginItem = loginItem
        _section = State(initialValue: section)
        _form = State(initialValue: SettingsForm(controller: controller))
        _transfer = State(initialValue: BackupTransfer(controller: controller, backup: backup))
    }

    var body: some View {
        VStack(spacing: 0) {
            sectionPage
            // 字段保存失败显示在所属行；这里只呈现导出、恢复等非字段动作的错误。
            if controller.errorMessage != nil {
                ControllerErrorNotice(controller: controller)
                    .padding(.horizontal, FocusDesign.Space.page)
                    .padding(.bottom, FocusDesign.Space.row)
            }
        }
        .groupBoxStyle(FocusGroupBoxStyle())
        .toolbar {
            ToolbarItem(id: "settings.section", placement: .principal) {
                Picker(L10n.text("设置分区", "Settings sections"), selection: $section) {
                    ForEach(SettingsSection.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .accessibilityIdentifier("settings.section")
            }
        }
        .onChange(of: section) { _, _ in form.clearFailures() }
        // 用户可能在系统设置中改过登录项：出现和重新激活时回读。
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
        .onChange(of: transfer.preparedImport != nil, initial: true) { _, presented in
            navigation.isPagePresenting = presented
        }
        .sheet(item: $transfer.preparedImport) { prepared in
            ImportReview(controller: controller, backup: backup, prepared: prepared) {
                transfer.completeImport()
            }
        }
    }

    @ViewBuilder private var sectionPage: some View {
        switch section {
        case .display:
            DisplaySettings(form: form, loginItem: loginItem)
        case .reminders:
            ReminderSettings(form: form, editCutoff: { navigation.showGoalEditor() })
        case .time:
            TimeSettings(form: form)
        case .data:
            DataSettings(controller: controller, backup: backup, transfer: transfer)
        }
    }
}
