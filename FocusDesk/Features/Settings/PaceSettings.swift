/**
 * [INPUT]: 依赖 L10n、SettingsForm 的偏好绑定、ReminderPace 的当日分界、SessionTimeView 与设置控件。
 * [OUTPUT]: 提供配速开关、说明浮层与可展开的提示条件。展开行承载方式选择。
 * [POS]: 菜单栏卡片的末组。各行左对齐；关闭配速后，分界留在原位并降透明度禁用。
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
        SettingsRow(failure: form.failure(.paceColor)) {
            HStack(spacing: 0) {
                Text(L10n.text("配速提示", "Pace alerts"))
                PaceHelpButton()
            }
        } content: {
            SettingsSwitch(title: L10n.text("配速提示", "Pace alerts"), isOn: form.preference(\.paceColorEnabled, field: .paceColor),
                           identifier: "settings.paceColor")
        }
        details.settingsParameter(active: preferences.paceColorEnabled)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            SettingsRow(failure: showsDetails ? form.failure(.paceMode) : nil) {
                Button { showsDetails.toggle() } label: {
                    HStack(spacing: FocusDesign.Space.tight) {
                        Text(L10n.text("提示条件", "Alert thresholds"))
                        Image(systemName: showsDetails ? "chevron.down" : "chevron.right")
                            .font(.caption).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsDetails ? L10n.text("已展开", "Expanded") : L10n.text("已折叠", "Collapsed"))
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
    }

    private var modeSummary: some View {
        Text(isManual ? L10n.text("手动", "Manual") : L10n.text("自动", "Automatic")).foregroundStyle(.secondary)
    }

    private var modePicker: some View {
        Picker(L10n.text("分界方式", "Threshold mode"), selection: form.preference(\.paceMode, field: .paceMode)) {
            Text(L10n.text("自动", "Automatic")).tag(ReminderPreferences.PaceMode.automatic)
            Text(L10n.text("手动", "Manual")).tag(ReminderPreferences.PaceMode.manual)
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
            threshold(L10n.text("配速偏紧", "Time is tight"), comparison: L10n.text("达到", "At"),
                      field: .paceAttention, value: form.preference(\.manualAttentionPercent, field: .paceAttention),
                      automatic: automatic.map { Self.percent($0.attention) },
                      range: 1...max(1, preferences.manualCriticalPercent - 1), identifier: "settings.attention")
            threshold(L10n.text("优先保底", "Prioritize minimum"), comparison: L10n.text("超过", "Above"),
                      field: .paceCritical, value: form.preference(\.manualCriticalPercent, field: .paceCritical),
                      automatic: automatic.map { Self.percent($0.critical) },
                      range: min(100, preferences.manualAttentionPercent + 1)...100, identifier: "settings.critical")
        }
    }

    private func threshold(_ label: String, comparison: String, field: SettingsField,
                           value: Binding<Int>, automatic: Int?, range: ClosedRange<Int>, identifier: String) -> some View {
        SettingsRow(label, failure: form.failure(field)) {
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
        .accessibilityLabel(L10n.text("配速说明", "About pace alerts"))
        .accessibilityHint(Self.formula + L10n.text("。", ". ") + Self.conditions)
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

    private static var formula: String { L10n.text("配速 = 目标还差的时长 ÷ 收工前剩余时长", "Pace = time needed to reach your goal ÷ time until wrap-up") }
    private static var conditions: String { L10n.text("达到橙线且未超过红线，提示配速偏紧。\n超过红线且保底未达，提示先完成保底。", "Orange means time is tight.\nAbove the red threshold, focus on reaching your minimum first.") }
}
