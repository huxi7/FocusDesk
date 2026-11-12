/**
 * [INPUT]: 依赖 ReminderSettings 的快照绑定和配速字段。
 * [OUTPUT]: 提供菜单栏显示偏好、提示样式与配速设置。
 * [POS]: 设置展开区的菜单栏卡片。字段只选择实际显示方式，不生成样式示例。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

extension ReminderSettings {
    var menuBarSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                SettingsRow("显示事项名称") {
                    reminderToggle("显示事项名称", keyPath: \.showsTitle, identifier: "settings.showsTitle")
                }
                Divider()
                SettingsRow("空闲时显示") {
                    Picker("空闲时显示", selection: preference(\.idleDisplay)) {
                        Text("离目标还差").tag(ReminderPreferences.IdleDisplay.remaining)
                        Text("今日累计").tag(ReminderPreferences.IdleDisplay.todayTotal)
                    }.accessibilityIdentifier("settings.idleDisplay")
                }
                Divider()
                SettingsRow("暂停时显示") {
                    Picker("暂停时显示", selection: preference(\.pausedDisplay)) {
                        Text("已暂停时长").tag(ReminderPreferences.PausedDisplay.pauseElapsed)
                        Text("本次累计").tag(ReminderPreferences.PausedDisplay.sessionTotal)
                    }.accessibilityIdentifier("settings.pausedDisplay")
                }
                Divider()
                SettingsRow("提示样式") {
                    Picker("提示样式", selection: preference(\.alertStyle)) {
                        Text("文字变色").tag(ReminderPreferences.AlertStyle.coloredText)
                        Text("彩色圆点").tag(ReminderPreferences.AlertStyle.dot)
                    }.accessibilityIdentifier("settings.alertStyle")
                }
                Divider()
                paceSettings
            }.pickerStyle(.menu).labelsHidden()
        } label: { Text("菜单栏") }
    }
}
