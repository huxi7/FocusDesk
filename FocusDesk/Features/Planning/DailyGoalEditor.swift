/**
 * [INPUT]: 依赖计划控制器、分类快照与共享编辑外壳。
 * [OUTPUT]: 按启用、时长、统计分类排序，停用时保留配置。
 * [POS]: 工作台弹层冻结目标草稿；失败保留输入，冲突须重新载入。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct DailyGoalEditor: View {
    @Bindable var controller: SessionController
    let plan: FocusPlanController
    @Environment(\.dismiss) private var dismiss
    @ViewState private var targetSeconds: Double
    @ViewState private var enabled: Bool
    @ViewState private var allCategories: Bool
    @ViewState private var selectedIDs: Set<UUID>
    @ViewState private var baseline: DailyGoal?

    init(controller: SessionController, plan: FocusPlanController) {
        self.controller = controller
        self.plan = plan
        let current = controller.snapshot.dailyGoal
        let goal = current ?? DailyGoal()
        _targetSeconds = State(initialValue: goal.targetSeconds)
        _enabled = State(initialValue: goal.isEnabled)
        _allCategories = State(initialValue: goal.categoryIDs == nil)
        _selectedIDs = State(initialValue: Set(goal.categoryIDs ?? []))
        _baseline = State(initialValue: current)
    }

    private var categories: [CategoryRecord] {
        controller.snapshot.categories
            .filter { !$0.isArchived || selectedIDs.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var hasConflict: Bool { baseline != controller.snapshot.dailyGoal }
    private var canSave: Bool {
        targetSeconds.isFinite && (900...86400).contains(targetSeconds) && !hasConflict
            && (!enabled || allCategories || !selectedIDs.isEmpty)
    }

    var body: some View {
        EditorSheet(title: "每日专注目标", controller: controller) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                    EditorToggle(title: "启用每日目标", isOn: $enabled, identifier: "goal.enabled")
                    if !enabled {
                        Text("每日目标已停用，时长和统计分类设置已保留。")
                            .font(FocusDesign.detail).foregroundStyle(.secondary)
                    }
                }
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
                        Stepper("调整目标时长", value: $targetSeconds, in: 900...86400, step: 900)
                            .labelsHidden().help("每次调整 15 分钟")
                    }
                    .fixedSize()
                }
                .disabled(!enabled)
                Divider()
                VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                    Text("统计分类").font(.headline)
                    Picker("统计分类", selection: $allCategories) {
                        Text("全部分类").tag(true)
                        Text("指定分类").tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("goal.categoryScope")
                    if !allCategories {
                        if categories.isEmpty {
                            Text("暂无分类，可先选择全部分类。")
                                .font(FocusDesign.detail).foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                                ForEach(categories) { category in
                                    Toggle(category.name + (category.isArchived ? "（已归档）" : ""), isOn: Binding(
                                        get: { selectedIDs.contains(category.id) },
                                        set: { selected in
                                            if selected { selectedIDs.insert(category.id) }
                                            else { selectedIDs.remove(category.id) }
                                        }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        if enabled && selectedIDs.isEmpty {
                            Text("至少选择一个分类。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(!enabled)
                if !(900...86400).contains(targetSeconds) {
                    Text("目标时长应在 15 分钟到 24 小时之间。")
                        .font(.caption).foregroundStyle(.red)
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
            hours ? Int(targetSeconds) / 3600 : Int(targetSeconds) % 3600 / 60
        }, set: { value in
            let h = hours ? min(24, max(0, value)) : Int(targetSeconds) / 3600
            let m = hours ? Int(targetSeconds) % 3600 / 60 : min(59, max(0, value))
            targetSeconds = min(86400, Double(h) * 3600 + Double(m) * 60)
        })
    }

    private func save() {
        guard canSave else { return }
        let ids = allCategories || (!enabled && selectedIDs.isEmpty) ? nil : selectedIDs.sorted { $0.uuidString < $1.uuidString }
        let goal = DailyGoal(targetSeconds: targetSeconds, categoryIDs: ids, isEnabled: enabled)
        if controller.perform({ try plan.saveGoal(goal) }) { dismiss() }
    }

    private func reload() {
        baseline = controller.snapshot.dailyGoal
        let goal = baseline ?? DailyGoal()
        targetSeconds = goal.targetSeconds
        enabled = goal.isEnabled
        allCategories = goal.categoryIDs == nil
        selectedIDs = Set(goal.categoryIDs ?? [])
    }
}
