/**
 * [INPUT]: 依赖 L10n、SettingsForm 的日界绑定与行内失败、DayBoundary 的可选日界小时、快照的统计时区与共享设置控件。
 * [OUTPUT]: 提供 TimeSettings：一天开始于、统计时区与仪式触发时刻。
 * [POS]: 设置的时间分区。日界经控制器提交，失败后回读当前值并在本行标红。
 *        统计时区与仪式触发时刻只读。仪式触发时刻就是收工钟点，在计划页修改。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct TimeSettings: View {
    let form: SettingsForm

    var body: some View {
        SettingsPage {
            GroupBox {
                VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                    SettingsRow(L10n.text("一天开始于", "Day starts at"), failure: form.failure(.dayStart)) {
                        Picker(L10n.text("一天开始于", "Day starts at"), selection: form.dayStartHour) {
                            ForEach(DayBoundary.startHours, id: \.self) { hour in
                                Text(Self.clock(hour * 60)).monospacedDigit().tag(hour)
                            }
                        }
                        .pickerStyle(.menu).labelsHidden()
                        .accessibilityIdentifier("settings.dayStartHour")
                    }
                    Divider()
                    SettingsRow(L10n.text("统计时区", "Time zone")) {
                        Text(form.controller.snapshot.timeZoneIdentifier).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("settings.timeZone")
                    }
                    Divider()
                    SettingsRow(L10n.text("仪式触发时刻", "Daily recap")) {
                        Text(Self.clock(form.controller.snapshot.endOfDayMinutes)).monospacedDigit().foregroundStyle(.secondary)
                            .help(L10n.text("仪式在收工时间之后出现。收工时间在计划页修改。", "The recap appears after wrap-up. Change the wrap-up time in Plan."))
                            .accessibilityIdentifier("settings.ritualTime")
                    }
                }
            } label: { Text(L10n.text("时间", "Time")) }
        }
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
