/**
 * [INPUT]: 依赖 SettingsForm 的日界绑定与行内失败、DayBoundary 的可选日界小时、快照的统计时区与共享设置控件。
 * [OUTPUT]: 提供 TimeSettings：一天开始于、统计时区与仪式触发时刻。
 * [POS]: 设置的时间分区。日界经控制器提交，失败后回读当前值并在本行标红。
 *        统计时区与仪式触发时刻只读；本阶段不实现仪式逻辑。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct TimeSettings: View {
    let form: SettingsForm

    /// 日结束仪式的默认触发时刻，自午夜起的分钟数。仪式上线后改由 Domain 提供。
    static let ritualTriggerMinutes = 23 * 60

    var body: some View {
        SettingsPage {
            GroupBox {
                VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                    SettingsRow("一天开始于", failure: form.failure(.dayStart)) {
                        Picker("一天开始于", selection: form.dayStartHour) {
                            ForEach(DayBoundary.startHours, id: \.self) { hour in
                                Text(Self.clock(hour * 60)).monospacedDigit().tag(hour)
                            }
                        }
                        .pickerStyle(.menu).labelsHidden()
                        .accessibilityIdentifier("settings.dayStartHour")
                    }
                    Divider()
                    SettingsRow("统计时区") {
                        Text(form.controller.snapshot.timeZoneIdentifier).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("settings.timeZone")
                    }
                    Divider()
                    SettingsRow("仪式触发时刻") {
                        Text(Self.clock(Self.ritualTriggerMinutes)).monospacedDigit().foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.ritualTime")
                    }
                }
            } label: { Text("时间") }
        }
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
