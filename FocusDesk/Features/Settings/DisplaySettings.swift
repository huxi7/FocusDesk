/**
 * [INPUT]: 依赖 SettingsForm、MenuBarPreview、PaceSettings、LoginItemSetting 与共享设置控件。
 * [OUTPUT]: 提供显示分区和共用的菜单栏卡片。开发预览可传入配速样式。
 * [POS]: 显示分区将菜单栏与启动分成两张卡片。菜单栏预览放在首行，设置使用并排排布。
 *        登录项从系统回读，失败文案只出现在登录项所在行。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct DisplaySettings: View {
    let form: SettingsForm
    let loginItem: LoginItemSetting
    var showsPaceDetails = false

    var body: some View {
        SettingsPage {
            MenuBarSettings(form: form, showsPaceDetails: showsPaceDetails)
            launchSection
        }
    }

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

// MARK: - 菜单栏卡片

struct MenuBarSettings: View {
    let form: SettingsForm
    var showsPaceDetails = false
    var paceLayout: PaceSettings.Layout = .refined

    private var preferences: ReminderPreferences { form.controller.snapshot.reminderPreferences }

    var body: some View {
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
                PaceSettings(form: form, layout: paceLayout, showsDetails: showsPaceDetails)
            }.pickerStyle(.menu).labelsHidden()
        } label: { Text("菜单栏") }
    }
}
