/**
 * [INPUT]: 依赖 SettingsForm 的偏好绑定与行内失败、ReminderPreferences 的取值范围、快照的收工钟点与共享设置控件。
 * [OUTPUT]: 提供 ReminderSettings：开工、暂停、收工提醒的开关与分钟数，收工时间的只读展示与计划页入口，提醒间隔。
 * [POS]: 设置的提醒分区。开关与分钟数同排；关闭开关后分钟数保留原位与原值。
 *        收工钟点只在计划页编辑；本页不持有目标草稿。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReminderSettings: View {
    let form: SettingsForm
    /// 前往计划页修改收工钟点。
    var editCutoff: () -> Void = {}

    private var snapshot: WorkspaceSnapshot { form.controller.snapshot }
    private var preferences: ReminderPreferences { snapshot.reminderPreferences }

    var body: some View {
        SettingsPage {
            GroupBox {
                VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                    reminderRow("开工提醒", field: .startReminder,
                                enabled: \.startReminderEnabled, minutes: \.startReminderMinutes,
                                range: ReminderPreferences.startReminderRange, unit: "分钟后",
                                toggleID: "settings.startReminder", numberID: "settings.startMinutes")
                    Divider()
                    reminderRow("暂停提醒", field: .pauseReminder,
                                enabled: \.pauseReminderEnabled, minutes: \.pauseReminderMinutes,
                                range: ReminderPreferences.pauseReminderRange, unit: "分钟后",
                                toggleID: "settings.pauseReminder", numberID: "settings.pauseMinutes")
                    Divider()
                    reminderRow("收工提醒", field: .wrapUp,
                                enabled: \.wrapUpEnabled, minutes: \.wrapUpLeadMinutes,
                                range: ReminderPreferences.wrapUpLeadRange, unit: "分钟前",
                                toggleID: "settings.wrapUp", numberID: "settings.wrapUpMinutes")
                    SettingsRow("收工时间") {
                        HStack(spacing: FocusDesign.Space.row) {
                            Text(cutoffLabel).monospacedDigit().foregroundStyle(.secondary)
                                .accessibilityIdentifier("settings.cutoff")
                            Button("在计划页修改", action: editCutoff)
                                .buttonStyle(.borderless)
                                .accessibilityLabel("在计划页修改收工时间，当前 \(cutoffLabel)")
                                .accessibilityIdentifier("settings.editCutoff")
                        }
                    }
                    Divider()
                    SettingsRow("提醒间隔", failure: form.failure(.escalation)) {
                        SettingsNumber(title: "提醒间隔", value: form.preference(\.escalationMinutes, field: .escalation),
                                       range: ReminderPreferences.escalationRange, identifier: "settings.escalationMinutes")
                    }
                }
            } label: { Text("提醒") }
        }
    }

    /// 开关与分钟数属于同一字段：任一保存失败都标在本行。
    private func reminderRow(_ title: String, field: SettingsField,
                             enabled: WritableKeyPath<ReminderPreferences, Bool>,
                             minutes: WritableKeyPath<ReminderPreferences, Int>, range: ClosedRange<Int>,
                             unit: String, toggleID: String, numberID: String) -> some View {
        SettingsRow(title, failure: form.failure(field)) {
            HStack(spacing: FocusDesign.Space.group) {
                SettingsNumber(title: title, value: form.preference(minutes, field: field),
                               range: range, unit: unit, identifier: numberID)
                    .settingsParameter(active: preferences[keyPath: enabled])
                SettingsSwitch(title: title, isOn: form.preference(enabled, field: field), identifier: toggleID)
            }
        }
    }

    private var cutoffLabel: String {
        let minutes = snapshot.endOfDayMinutes
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
