/**
 * [INPUT]: 依赖 DailyGoalDraft、计划控制器、分类快照、共享编辑外壳与 CategoryLabel 的分类色点。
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
        EditorSheet(title: "每日专注目标", controller: controller) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                EditorToggle(title: "启用每日目标", isOn: $draft.goal.isEnabled, identifier: "goal.enabled")
                EditorRow("目标时长") {
                    HStack(spacing: FocusDesign.Space.control) {
                        TextField("小时", value: durationPart(hours: true), format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 44).multilineTextAlignment(.trailing)
                            .accessibilityLabel("目标小时数").accessibilityIdentifier("goal.hours")
                        Text("小时").foregroundStyle(.secondary)
                        TextField("分钟", value: durationPart(hours: false), format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 44).multilineTextAlignment(.trailing)
                            .accessibilityLabel("目标分钟数").accessibilityIdentifier("goal.minutes")
                        Text("分钟").foregroundStyle(.secondary)
                        Stepper("调整目标时长", value: $draft.goal.targetSeconds, in: DailyGoal.durationRange, step: DailyGoal.durationStep)
                            .labelsHidden().help("每次调整 15 分钟")
                    }
                    .fixedSize()
                }
                .disabled(!draft.goal.isEnabled)
                EditorRow("保底") {
                    HStack(spacing: FocusDesign.Space.control) {
                        Text(FocusPresentation.shortDuration(draft.goal.floorSeconds)).monospacedDigit()
                        Stepper("调整保底", value: $draft.goal.floorSeconds,
                                in: DailyGoal.durationRange, step: DailyGoal.durationStep)
                            .labelsHidden().accessibilityIdentifier("goal.floor")
                    }.fixedSize()
                }
                .disabled(!draft.goal.isEnabled)
                if draft.goal.floorSeconds > draft.goal.targetSeconds {
                    Button("保底设为目标时长") { draft.goal.floorSeconds = draft.goal.targetSeconds }
                        .disabled(!DailyGoal.durationRange.contains(draft.goal.targetSeconds))
                        .accessibilityIdentifier("goal.matchFloor")
                }
                Divider()
                EditorRow("收工时间") {
                    HStack(spacing: FocusDesign.Space.tight) {
                        Picker("收工小时", selection: endOfDayPart(hours: true)) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                        }.accessibilityIdentifier("goal.endHour")
                        Text(":")
                        Picker("收工分钟", selection: endOfDayPart(hours: false)) {
                            ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                        }.accessibilityIdentifier("goal.endMinute")
                    }.pickerStyle(.menu).labelsHidden().fixedSize().monospacedDigit()
                }
                Divider()
                VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                    Text("统计分类").font(.headline)
                    Picker("统计分类", selection: $draft.allCategories) {
                        Text("全部分类").tag(true)
                        Text("指定分类").tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("goal.categoryScope")
                    if !draft.allCategories {
                        if categories.isEmpty {
                            Text("暂无分类，可先选择全部分类。")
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
                                        CategoryLabel(category.name + (category.isArchived ? "（已归档）" : ""),
                                                      token: category.colorToken)
                                    }
                                    .toggleStyle(.checkbox)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        if draft.goal.isEnabled && draft.selectedIDs.isEmpty {
                            Text("至少选择一个分类。")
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
                        Text("每日目标已在其他位置更改。")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("载入最新目标", action: reload)
                    }
                }
            }
        } actions: {
            Spacer()
            Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("保存", action: save)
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
