/**
 * [INPUT]: 依赖 SettingsForm 的偏好绑定与行内失败、ReminderPace 的自动分界、SessionTimeView 的显示时钟与共享设置控件。
 * [OUTPUT]: 提供 PaceSettings：配速提示开关与默认折叠的配速分界。
 * [POS]: 显示分区菜单栏卡片的配速行组。关闭配速提示后分界保留原位并变淡。
 *        自动与手动共用两行分界：自动时只读显示引擎同一日账本的数值，手动时可编辑。切换方式不移动布局。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct PaceSettings: View {
    let form: SettingsForm
    @ViewState var showsDetails = false

    private var controller: SessionController { form.controller }
    private var preferences: ReminderPreferences { controller.snapshot.reminderPreferences }
    private var isManual: Bool { preferences.paceMode == .manual }

    var body: some View {
        SettingsRow("配速提示", failure: form.failure(.paceColor)) {
            SettingsSwitch(title: "配速提示", isOn: form.preference(\.paceColorEnabled, field: .paceColor),
                           identifier: "settings.paceColor")
        }
        DisclosureGroup(isExpanded: $showsDetails) {
            details.padding(.top, FocusDesign.Space.control)
        } label: {
            HStack {
                Text("配速分界")
                Spacer()
                Text(isManual ? "手动" : "自动").foregroundStyle(.secondary)
            }.accessibilityIdentifier("settings.paceDetails")
        }
        .disclosureGroupStyle(RowDisclosureStyle())
        .padding(.vertical, FocusDesign.Space.tight)
        .settingsParameter(active: preferences.paceColorEnabled)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            SettingsRow("分界方式", failure: form.failure(.paceMode)) {
                Picker("分界方式", selection: form.preference(\.paceMode, field: .paceMode)) {
                    Text("自动").tag(ReminderPreferences.PaceMode.automatic)
                    Text("手动").tag(ReminderPreferences.PaceMode.manual)
                }.pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("settings.paceMode")
            }
            if isManual {
                thresholds(attention: form.preference(\.manualAttentionPercent, field: .paceAttention),
                           critical: form.preference(\.manualCriticalPercent, field: .paceCritical))
            } else {
                // 自动分界随统计日与记录变化；显示时钟按分钟刷新。
                SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                    let automatic = ReminderPace.automaticThresholds(snapshot: controller.snapshot, now: now)
                    thresholds(attention: .constant(Self.percent(automatic.attention)),
                               critical: .constant(Self.percent(automatic.critical)))
                }
            }
        }
        .padding(.leading, FocusDesign.Space.section)
    }

    /// 手动时橙线必须小于红线；自动时两行只读，范围取完整百分比。
    private func thresholds(attention: Binding<Int>, critical: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            SettingsRow("橙色分界", failure: form.failure(.paceAttention)) {
                SettingsNumber(title: "橙色分界", value: attention,
                               range: isManual ? 1...max(1, preferences.manualCriticalPercent - 1) : Self.automaticRange,
                               unit: "%", identifier: "settings.attention")
            }
            SettingsRow("红色分界", failure: form.failure(.paceCritical)) {
                SettingsNumber(title: "红色分界", value: critical,
                               range: isManual ? min(100, preferences.manualAttentionPercent + 1)...100 : Self.automaticRange,
                               unit: "%", identifier: "settings.critical")
            }
        }
        .disabled(!isManual)
    }

    private static let automaticRange = 0...100

    static func percent(_ ratio: Double) -> Int {
        guard ratio.isFinite else { return 0 }
        return min(automaticRange.upperBound, max(automaticRange.lowerBound, Int((ratio * 100).rounded())))
    }
}
