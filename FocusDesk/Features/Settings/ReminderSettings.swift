/**
 * [INPUT]: 依赖 ReminderPreferences、ReminderPace 和共享设置控件。
 * [OUTPUT]: 组合菜单栏与提醒卡片；配速分界按需展开。
 * [POS]: 在设置展开区读取当前快照。失败重建控件，不持有另一份偏好。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReminderSettings: View {
    @Bindable var controller: SessionController
    var editGoal: () -> Void = {}
    @ViewState private var failedSaveCount = 0
    @ViewState var showsPaceDetails = false

    var preferences: ReminderPreferences { controller.snapshot.reminderPreferences }

    var body: some View {
        Group {
            menuBarSection
            reminderSection
        }.id(failedSaveCount)
    }

    private var reminderSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                reminderRow("开工提醒", enabled: \.startReminderEnabled, minutes: \.startReminderMinutes,
                            range: ReminderPreferences.startReminderRange, unit: "分钟后",
                            toggleID: "settings.startReminder", numberID: "settings.startMinutes")
                Divider()
                reminderRow("暂停提醒", enabled: \.pauseReminderEnabled, minutes: \.pauseReminderMinutes,
                            range: ReminderPreferences.pauseReminderRange, unit: "分钟后",
                            toggleID: "settings.pauseReminder", numberID: "settings.pauseMinutes")
                Divider()
                reminderRow("收工提醒", enabled: \.wrapUpEnabled, minutes: \.wrapUpLeadMinutes,
                            range: ReminderPreferences.wrapUpLeadRange, unit: "分钟前",
                            toggleID: "settings.wrapUp", numberID: "settings.wrapUpMinutes")
                if preferences.wrapUpEnabled {
                    SettingsRow("收工时间") {
                        Button(cutoffLabel, action: editGoal)
                            .monospacedDigit().buttonStyle(.borderless)
                            .accessibilityLabel("调整收工时间，\(cutoffLabel)")
                            .accessibilityIdentifier("settings.editCutoff")
                    }
                }
                Divider()
                SettingsRow("提醒间隔") {
                    SettingsNumber(title: "提醒间隔", value: preference(\.escalationMinutes),
                                   range: ReminderPreferences.escalationRange, identifier: "settings.escalationMinutes")
                }
            }
        } label: { Text("提醒") }
    }

    private func reminderRow(_ title: String, enabled: WritableKeyPath<ReminderPreferences, Bool>,
                             minutes: WritableKeyPath<ReminderPreferences, Int>, range: ClosedRange<Int>,
                             unit: String, toggleID: String, numberID: String) -> some View {
        SettingsRow(title) {
            HStack(spacing: FocusDesign.Space.group) {
                if preferences[keyPath: enabled] {
                    SettingsNumber(title: title, value: preference(minutes), range: range, unit: unit, identifier: numberID)
                }
                reminderToggle(title, keyPath: enabled, identifier: toggleID)
            }
        }
    }

    var paceSettings: some View {
        Group {
            SettingsRow("配速提示") {
                reminderToggle("配速提示", keyPath: \.paceColorEnabled, identifier: "settings.paceColor")
            }
            if preferences.paceColorEnabled {
                DisclosureGroup(isExpanded: $showsPaceDetails) {
                    paceDetails.padding(.top, FocusDesign.Space.control)
                } label: {
                    HStack {
                        Text("配速分界")
                        Spacer()
                        Text(preferences.paceMode == .automatic ? "自动" : "手动").foregroundStyle(.secondary)
                    }.accessibilityIdentifier("settings.paceDetails")
                }
                .disclosureGroupStyle(RowDisclosureStyle())
                .padding(.vertical, FocusDesign.Space.tight)
            }
        }
    }

    private var paceDetails: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            SettingsRow("分界方式") {
                Picker("分界方式", selection: preference(\.paceMode)) {
                    Text("自动").tag(ReminderPreferences.PaceMode.automatic)
                    Text("手动").tag(ReminderPreferences.PaceMode.manual)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
                    .accessibilityIdentifier("settings.paceMode")
            }
            if preferences.paceMode == .automatic {
                SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                    let thresholds = ReminderPace.automaticThresholds(snapshot: controller.snapshot, now: now)
                    SettingsRow("橙色 / 红色") {
                        Text("\(Int((thresholds.attention * 100).rounded()))% / \(Int((thresholds.critical * 100).rounded()))%")
                            .monospacedDigit().foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.automaticThresholds")
                    }
                }
            } else {
                SettingsRow("橙色提醒") {
                    SettingsNumber(title: "橙色提醒", value: preference(\.manualAttentionPercent),
                                   range: 1...max(1, preferences.manualCriticalPercent - 1),
                                   unit: "%", identifier: "settings.attention")
                }
                SettingsRow("红色提醒") {
                    SettingsNumber(title: "红色提醒", value: preference(\.manualCriticalPercent),
                                   range: min(100, preferences.manualAttentionPercent + 1)...100,
                                   unit: "%", identifier: "settings.critical")
                }
            }
            SettingsRow("每日目标") {
                Button(controller.snapshot.dailyGoal?.isEnabled == true ? "调整目标" : "设置目标", action: editGoal)
                    .buttonStyle(.borderless).accessibilityIdentifier("settings.setupGoal")
            }
        }
        .padding(.leading, FocusDesign.Space.section)
    }

    private var cutoffLabel: String {
        let minutes = controller.snapshot.endOfDayMinutes
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    func reminderToggle(_ title: String, keyPath: WritableKeyPath<ReminderPreferences, Bool>, identifier: String) -> some View {
        Toggle(title, isOn: preference(keyPath)).labelsHidden().toggleStyle(.switch)
            .accessibilityIdentifier(identifier)
    }

    func preference<Value>(_ keyPath: WritableKeyPath<ReminderPreferences, Value>) -> Binding<Value> {
        Binding(get: { controller.snapshot.reminderPreferences[keyPath: keyPath] }, set: { value in
            var next = controller.snapshot.reminderPreferences
            next[keyPath: keyPath] = value
            if !controller.perform({ try controller.savePreferences(next) }) { failedSaveCount += 1 }
        })
    }
}
