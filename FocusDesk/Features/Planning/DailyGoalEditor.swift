/**
 * [INPUT]: 依赖 L10n 的中英文文案、DailyGoalDraft、计划控制器、分类快照、共享编辑外壳与 CategoryLabel 的分类色点。
 * [OUTPUT]: 编辑目标、保底、收工钟点与统计分类；停用目标仍可保存收工时间。分类勾选项的名称前带色点。
 * [POS]: 工作台弹层冻结目标草稿；失败保留输入，冲突须重新载入。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct DailyGoalEditor: View {
    @Bindable var controller: SessionController
    let plan: FocusPlanController
    @Environment(\.dismiss) private var dismiss
    @ViewState private var draft: DailyGoalDraft

    init(controller: SessionController, plan: FocusPlanController) {
        self.controller = controller
        self.plan = plan
        _draft = State(initialValue: DailyGoalDraft(controller.snapshot.dailyGoal))
    }

    private var categories: [CategoryRecord] {
        controller.snapshot.categories
            .filter { !$0.isArchived || draft.selectedIDs.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var hasConflict: Bool { draft.baseline != controller.snapshot.dailyGoal }
    private var validationMessage: String? { draft.validationMessage(in: controller.snapshot) }
    private var canSave: Bool { validationMessage == nil && !hasConflict }

    var body: some View {
        EditorSheet(title: L10n.text("每日专注目标", "Daily goal"), controller: controller) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                EditorToggle(title: L10n.text("启用每日目标", "Enable daily goal"), isOn: $draft.goal.isEnabled, identifier: "goal.enabled")
                EditorRow(L10n.text("目标时长", "Duration")) {
                    HStack(spacing: FocusDesign.Space.control) {
                        TextField(L10n.text("小时", "hr"), value: durationPart(hours: true), format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 44).multilineTextAlignment(.trailing)
                            .accessibilityLabel(L10n.text("目标小时数", "Goal in hours")).accessibilityIdentifier("goal.hours")
                        Text(L10n.text("小时", "hr")).foregroundStyle(.secondary)
                        TextField(L10n.text("分钟", "min"), value: durationPart(hours: false), format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 44).multilineTextAlignment(.trailing)
                            .accessibilityLabel(L10n.text("目标分钟数", "Goal in minutes")).accessibilityIdentifier("goal.minutes")
                        Text(L10n.text("分钟", "min")).foregroundStyle(.secondary)
                        Stepper(L10n.text("调整目标时长", "Adjust goal duration"), value: $draft.goal.targetSeconds, in: DailyGoal.durationRange, step: DailyGoal.durationStep)
                            .labelsHidden().help(L10n.text("每次调整 15 分钟", "Adjust in 15-minute increments"))
                    }
                    .fixedSize()
                }
                .disabled(!draft.goal.isEnabled)
                EditorRow(L10n.text("保底", "Minimum")) {
                    HStack(spacing: FocusDesign.Space.control) {
                        Text(FocusPresentation.shortDuration(draft.goal.floorSeconds)).monospacedDigit()
                        Stepper(L10n.text("调整保底", "Adjust minimum"), value: $draft.goal.floorSeconds,
                                in: DailyGoal.durationRange, step: DailyGoal.durationStep)
                            .labelsHidden().accessibilityIdentifier("goal.floor")
                    }.fixedSize()
                }
                .disabled(!draft.goal.isEnabled)
                if draft.goal.floorSeconds > draft.goal.targetSeconds {
                    Button(L10n.text("保底设为目标时长", "Match minimum to goal")) { draft.goal.floorSeconds = draft.goal.targetSeconds }
                        .disabled(!DailyGoal.durationRange.contains(draft.goal.targetSeconds))
                        .accessibilityIdentifier("goal.matchFloor")
                }
                Divider()
                EditorRow(L10n.text("收工时间", "Wrap-up time")) {
                    HStack(spacing: FocusDesign.Space.tight) {
                        Picker(L10n.text("收工小时", "Wrap-up hour"), selection: endOfDayPart(hours: true)) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                        }.accessibilityIdentifier("goal.endHour")
                        Text(":")
                        Picker(L10n.text("收工分钟", "Wrap-up minute"), selection: endOfDayPart(hours: false)) {
                            ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                        }.accessibilityIdentifier("goal.endMinute")
                    }.pickerStyle(.menu).labelsHidden().fixedSize().monospacedDigit()
                }
                Divider()
                VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                    Text(L10n.text("统计分类", "Categories that count toward your goal")).font(.headline)
                    Picker(L10n.text("统计分类", "Categories that count toward your goal"), selection: $draft.allCategories) {
                        Text(L10n.text("全部分类", "All categories")).tag(true)
                        Text(L10n.text("指定分类", "Selected categories")).tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("goal.categoryScope")
                    if !draft.allCategories {
                        if categories.isEmpty {
                            Text(L10n.text("暂无分类，可先选择全部分类。", "No categories yet. Select All categories for now."))
                                .font(FocusDesign.detail).foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                                ForEach(categories) { category in
                                    Toggle(isOn: Binding(
                                        get: { draft.selectedIDs.contains(category.id) },
                                        set: { selected in
                                            if selected { draft.selectedIDs.insert(category.id) }
                                            else { draft.selectedIDs.remove(category.id) }
                                        }
                                    )) {
                                        CategoryLabel(category.name + (category.isArchived ? L10n.text("（已归档）", " (archived)") : ""),
                                                      token: category.colorToken)
                                    }
                                    .toggleStyle(.checkbox)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        if draft.goal.isEnabled && draft.selectedIDs.isEmpty {
                            Text(L10n.text("至少选择一个分类。", "Select at least one category."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(!draft.goal.isEnabled)
                if let validationMessage {
                    Text(validationMessage).font(.caption).foregroundStyle(.red)
                }
                if hasConflict {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                        Text(L10n.text("每日目标已在其他位置更改。", "Your daily goal changed elsewhere."))
                            .font(.callout).foregroundStyle(.secondary)
                        Button(L10n.text("载入最新目标", "Reload goal"), action: reload)
                    }
                }
            }
        } actions: {
            Spacer()
            Button(L10n.text("取消", "Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(L10n.text("保存", "Save"), action: save)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave).accessibilityIdentifier("goal.save")
        }
    }

    private func durationPart(hours: Bool) -> Binding<Int> {
        Binding(get: {
            hours ? Int(draft.goal.targetSeconds) / 3600 : Int(draft.goal.targetSeconds) % 3600 / 60
        }, set: { value in
            let h = hours ? min(24, max(0, value)) : Int(draft.goal.targetSeconds) / 3600
            let m = hours ? Int(draft.goal.targetSeconds) % 3600 / 60 : min(59, max(0, value))
            draft.goal.targetSeconds = min(86400, Double(h) * 3600 + Double(m) * 60)
        })
    }

    private func endOfDayPart(hours: Bool) -> Binding<Int> {
        Binding(get: {
            hours ? draft.goal.endOfDayMinutes / 60 : draft.goal.endOfDayMinutes % 60
        }, set: { value in
            let hour = hours ? value : draft.goal.endOfDayMinutes / 60
            let minute = hours ? draft.goal.endOfDayMinutes % 60 : value
            draft.goal.endOfDayMinutes = hour * 60 + minute
        })
    }

    private func save() {
        guard canSave else { return }
        if controller.perform({ try plan.saveGoal(draft.value) }) { dismiss() }
    }

    private func reload() {
        draft = DailyGoalDraft(controller.snapshot.dailyGoal)
    }
}
