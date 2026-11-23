/**
 * [INPUT]: 依赖 SettingsForm 的偏好绑定与行内失败、MenuBarPreview、PaceSettings、LoginItemSetting 的系统登录项状态与共享设置控件。
 * [OUTPUT]: 提供 DisplaySettings：菜单栏卡片含预览、显示内容、提示样式与配速；启动卡片含登录时打开。
 * [POS]: 设置的显示分区。菜单栏卡片首行显示通用暂停示例，反映暂停时长口径和提示样式。
 *        登录项以系统状态为准；开关失败后回读系统状态，并在本行标红。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct DisplaySettings: View {
    let form: SettingsForm
    let loginItem: LoginItemSetting
    var showsPaceDetails = false

    private var preferences: ReminderPreferences { form.controller.snapshot.reminderPreferences }

    var body: some View {
        SettingsPage {
            menuBarSection
            launchSection
        }
    }

    // MARK: - 菜单栏

    private var menuBarSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                SettingsRow("预览") {
                    MenuBarPreview(controller: form.controller, preferences: preferences)
                        .accessibilityIdentifier("settings.menuBarPreview")
                }
                Divider()
                SettingsRow("显示事项名称", failure: form.failure(.showsTitle)) {
                    SettingsSwitch(title: "显示事项名称", isOn: form.preference(\.showsTitle, field: .showsTitle),
                                   identifier: "settings.showsTitle")
                }
                Divider()
                SettingsRow("空闲时显示", failure: form.failure(.idleDisplay)) {
                    Picker("空闲时显示", selection: form.preference(\.idleDisplay, field: .idleDisplay)) {
                        Text("离目标还差").tag(ReminderPreferences.IdleDisplay.remaining)
                        Text("今日累计").tag(ReminderPreferences.IdleDisplay.todayTotal)
                    }.accessibilityIdentifier("settings.idleDisplay")
                }
                Divider()
                SettingsRow("暂停时显示", failure: form.failure(.pausedDisplay)) {
                    Picker("暂停时显示", selection: form.preference(\.pausedDisplay, field: .pausedDisplay)) {
                        Text("已暂停时长").tag(ReminderPreferences.PausedDisplay.pauseElapsed)
                        Text("本次累计").tag(ReminderPreferences.PausedDisplay.sessionTotal)
                    }.accessibilityIdentifier("settings.pausedDisplay")
                }
                Divider()
                SettingsRow("提示样式", failure: form.failure(.alertStyle)) {
                    Picker("提示样式", selection: form.preference(\.alertStyle, field: .alertStyle)) {
                        Text("文字变色").tag(ReminderPreferences.AlertStyle.coloredText)
                        Text("彩色圆点").tag(ReminderPreferences.AlertStyle.dot)
                    }.accessibilityIdentifier("settings.alertStyle")
                }
                Divider()
                PaceSettings(form: form, showsDetails: showsPaceDetails)
            }.pickerStyle(.menu).labelsHidden()
        } label: { Text("菜单栏") }
    }

    // MARK: - 启动

    private var launchSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                SettingsRow("登录时打开", failure: form.failure(.loginItem)) {
                    SettingsSwitch(title: "登录时打开", isOn: Binding(get: { loginItem.isOn }, set: { enabled in
                        form.commit(.loginItem) { try loginItem.setEnabled(enabled) }
                    }), identifier: "settings.loginItem")
                }
                switch loginItem.status {
                case .requiresApproval:
                    HStack(spacing: FocusDesign.Space.row) {
                        Text("系统设置中尚未允许").font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("打开登录项设置") { loginItem.openSystemSettings() }
                            .buttonStyle(.borderless).font(.callout)
                            .accessibilityIdentifier("settings.loginItemApproval")
                    }
                case .notFound:
                    Text("系统未找到本应用的登录项").font(.caption).foregroundStyle(.secondary)
                case .enabled, .disabled:
                    EmptyView()
                }
            }
        } label: { Text("启动") }
    }
}
