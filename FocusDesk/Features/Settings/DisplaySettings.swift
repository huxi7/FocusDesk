/**
 * [INPUT]: 依赖 L10n、AppPreferencesCard、SettingsForm、MenuBarPreview、PaceSettings、LoginItemSetting 与共享设置控件。
 * [OUTPUT]: 提供显示分区和共用的菜单栏卡片。
 * [POS]: 显示分区依次呈现通用与菜单栏。菜单栏卡片首行展示计时预览。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct DisplaySettings: View {
    let form: SettingsForm
    let loginItem: LoginItemSetting
    var showsPaceDetails = false

    var body: some View {
        SettingsPage {
            AppPreferencesCard(form: form, loginItem: loginItem)
            MenuBarSettings(form: form, showsPaceDetails: showsPaceDetails)
        }
    }
}

// MARK: - 菜单栏卡片

struct MenuBarSettings: View {
    let form: SettingsForm
    var showsPaceDetails = false

    private var preferences: ReminderPreferences { form.controller.snapshot.reminderPreferences }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                SettingsRow(L10n.text("预览", "Preview")) {
                    MenuBarPreview(controller: form.controller, preferences: preferences)
                        .accessibilityIdentifier("settings.menuBarPreview")
                }
                Divider()
                SettingsRow(L10n.text("显示事项名称", "Show task name"), failure: form.failure(.showsTitle)) {
                    SettingsSwitch(title: L10n.text("显示事项名称", "Show task name"), isOn: form.preference(\.showsTitle, field: .showsTitle),
                                   identifier: "settings.showsTitle")
                }
                Divider()
                SettingsRow(L10n.text("空闲时显示", "When idle"), failure: form.failure(.idleDisplay)) {
                    Picker(L10n.text("空闲时显示", "When idle"), selection: form.preference(\.idleDisplay, field: .idleDisplay)) {
                        Text(L10n.text("离目标还差", "Time to goal")).tag(ReminderPreferences.IdleDisplay.remaining)
                        Text(L10n.text("今日累计", "Focus today")).tag(ReminderPreferences.IdleDisplay.todayTotal)
                    }.accessibilityIdentifier("settings.idleDisplay")
                }
                Divider()
                SettingsRow(L10n.text("暂停时显示", "When paused"), failure: form.failure(.pausedDisplay)) {
                    Picker(L10n.text("暂停时显示", "When paused"), selection: form.preference(\.pausedDisplay, field: .pausedDisplay)) {
                        Text(L10n.text("已暂停时长", "Break duration")).tag(ReminderPreferences.PausedDisplay.pauseElapsed)
                        Text(L10n.text("本次累计", "Session total")).tag(ReminderPreferences.PausedDisplay.sessionTotal)
                    }.accessibilityIdentifier("settings.pausedDisplay")
                }
                Divider()
                SettingsRow(L10n.text("提示样式", "Alert style"), failure: form.failure(.alertStyle)) {
                    Picker(L10n.text("提示样式", "Alert style"), selection: form.preference(\.alertStyle, field: .alertStyle)) {
                        Text(L10n.text("文字变色", "Colored text")).tag(ReminderPreferences.AlertStyle.coloredText)
                        Text(L10n.text("彩色圆点", "Colored dot")).tag(ReminderPreferences.AlertStyle.dot)
                    }.accessibilityIdentifier("settings.alertStyle")
                }
                Divider()
                PaceSettings(form: form, showsDetails: showsPaceDetails)
            }.pickerStyle(.menu).labelsHidden()
        } label: { Text(L10n.text("菜单栏", "Menu bar")) }
    }
}
