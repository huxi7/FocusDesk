/**
 * [INPUT]: 依赖 SettingsForm 的偏好绑定、ReminderPace 的当日分界、SessionTimeView 与设置控件。
 * [OUTPUT]: 提供配速开关、说明浮层与可展开的提示条件。展开行承载方式选择。
 * [POS]: 菜单栏卡片的末组。新版各行左对齐。关闭配速后，分界留在原位。原版供开发预览对照。
 *        两种样式共用分界口径、偏好绑定与行内保存反馈。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct PaceSettings: View {
    enum Layout: String, CaseIterable {
        case refined = "新版", original = "原版"
    }

    let form: SettingsForm
    var layout: Layout = .refined
    @ViewState var showsDetails = false

    private var controller: SessionController { form.controller }
    private var preferences: ReminderPreferences { controller.snapshot.reminderPreferences }
    private var isManual: Bool { preferences.paceMode == .manual }

    var body: some View {
        SettingsRow(failure: form.failure(.paceColor)) {
            HStack(spacing: 0) {
                Text("配速提示")
                if layout == .refined { PaceHelpButton() }
            }
        } content: {
            SettingsSwitch(title: "配速提示", isOn: form.preference(\.paceColorEnabled, field: .paceColor),
                           identifier: "settings.paceColor")
        }
        details.settingsParameter(active: preferences.paceColorEnabled)
    }

    @ViewBuilder private var details: some View {
        if layout == .refined {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                SettingsRow(failure: showsDetails ? form.failure(.paceMode) : nil) {
                    Button { showsDetails.toggle() } label: {
                        HStack(spacing: FocusDesign.Space.tight) {
                            Text("提示条件")
                            Image(systemName: showsDetails ? "chevron.down" : "chevron.right")
                                .font(.caption).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showsDetails ? "已展开" : "已折叠")
                    .accessibilityIdentifier("settings.paceDetails")
                } content: {
                    if showsDetails {
                        modePicker
                    } else {
                        modeSummary.padding(.vertical, FocusDesign.Space.tight)
                    }
                }
                if showsDetails { thresholdValues }
            }
        } else {
            DisclosureGroup(isExpanded: $showsDetails) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                    SettingsRow("分界方式", failure: form.failure(.paceMode)) { modePicker }
                    thresholdValues
                }
                .padding(.leading, FocusDesign.Space.section)
                .padding(.top, FocusDesign.Space.control)
            } label: {
                HStack {
                    Text("配速分界")
                    Spacer()
                    modeSummary
                }.accessibilityIdentifier("settings.paceDetails")
            }
            .disclosureGroupStyle(RowDisclosureStyle())
            .padding(.vertical, FocusDesign.Space.tight)
        }
    }

    private var modeSummary: some View {
        Text(isManual ? "手动" : "自动").foregroundStyle(.secondary)
    }

    private var modePicker: some View {
        Picker("分界方式", selection: form.preference(\.paceMode, field: .paceMode)) {
            Text("自动").tag(ReminderPreferences.PaceMode.automatic)
            Text("手动").tag(ReminderPreferences.PaceMode.manual)
        }
        .pickerStyle(.segmented).labelsHidden()
        .accessibilityIdentifier("settings.paceMode")
    }

    @ViewBuilder private var thresholdValues: some View {
        if isManual {
            thresholds()
        } else {
            // 自动分界和引擎共用当日账本；按分钟回读。
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                thresholds(automatic: ReminderPace.automaticThresholds(snapshot: controller.snapshot, now: now))
            }
        }
    }

    private func thresholds(automatic: PaceThresholds? = nil) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            threshold(layout == .refined ? "配速偏紧" : "橙色分界", comparison: "达到",
                      field: .paceAttention, value: form.preference(\.manualAttentionPercent, field: .paceAttention),
                      automatic: automatic.map { Self.percent($0.attention) },
                      range: 1...max(1, preferences.manualCriticalPercent - 1), identifier: "settings.attention")
            threshold(layout == .refined ? "优先保底" : "红色分界", comparison: "超过",
                      field: .paceCritical, value: form.preference(\.manualCriticalPercent, field: .paceCritical),
                      automatic: automatic.map { Self.percent($0.critical) },
                      range: min(100, preferences.manualAttentionPercent + 1)...100, identifier: "settings.critical")
        }
    }

    private func threshold(_ label: String, comparison: String, field: SettingsField,
                           value: Binding<Int>, automatic: Int?, range: ClosedRange<Int>, identifier: String) -> some View {
        SettingsRow(label, failure: form.failure(field)) {
            if layout == .original {
                SettingsNumber(title: label, value: automatic.map { .constant($0) } ?? value,
                               range: automatic == nil ? range : Self.automaticRange, unit: "%", identifier: identifier)
                    .disabled(automatic != nil)
            } else {
                HStack(spacing: FocusDesign.Space.control) {
                    Text(comparison).foregroundStyle(.secondary)
                    if let automatic {
                        Text(Double(automatic) / 100, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .padding(.vertical, FocusDesign.Space.tight)
                    } else {
                        SettingsNumber(title: label, value: value, range: range, unit: "%", identifier: identifier,
                                       showsStepper: false)
                    }
                }
            }
        }
    }

    private static let automaticRange = 0...100

    private static func percent(_ ratio: Double) -> Int {
        guard ratio.isFinite else { return 0 }
        return min(automaticRange.upperBound, max(automaticRange.lowerBound, Int((ratio * 100).rounded())))
    }
}

// MARK: - 配速说明

private struct PaceHelpButton: View {
    private enum Presentation { case hovering, pinned }
    @ViewState private var presentation: Presentation?

    private var isPresented: Binding<Bool> {
        Binding(get: { presentation != nil }, set: { visible in
            if !visible { presentation = nil }
        })
    }

    var body: some View {
        Button {
            presentation = presentation == .pinned ? nil : .pinned
        } label: {
            Image(systemName: "info.circle")
                .font(.callout).foregroundStyle(.secondary)
                .padding(FocusDesign.Space.tight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("配速说明")
        .accessibilityHint("\(Self.formula)。\(Self.conditions)")
        .accessibilityIdentifier("settings.paceHelp")
        .onHover { hovering in
            guard presentation != .pinned else { return }
            presentation = hovering ? .hovering : nil
        }
        .popover(isPresented: isPresented, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                Text(Self.formula)
                Text(Self.conditions).foregroundStyle(.secondary)
            }
            .font(.callout)
            .lineSpacing(FocusDesign.Space.tight)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 256, alignment: .leading)
            .padding(FocusDesign.Space.row)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.paceExplanation")
            .onExitCommand { presentation = nil }
        }
    }

    private static let formula = "配速 = 目标还差的时长 ÷ 收工前剩余时长"
    private static let conditions = "达到橙线且未超过红线，提示配速偏紧。\n超过红线且保底未达，提示先完成保底。"
}
