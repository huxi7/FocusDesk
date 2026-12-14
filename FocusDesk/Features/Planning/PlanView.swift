/**
 * [INPUT]: 依赖 L10n 的中英文文案、FocusDesign、计划快照、倒计时列表、统一导航与 CategoryScopeText。
 * [OUTPUT]: 展示目标、保底和收工摘要，提供编辑入口与倒计时列表；指定分类的范围各带色点。
 * [POS]: 工作台计划页只组合摘要；目标内容留在卡内，编辑入口悬在标题行；列表预览注入不提交业务数据。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct PlanView: View {
    @Bindable var controller: SessionController
    let plan: FocusPlanController
    @Bindable var navigation: WorkbenchNavigation
    var previewFixtures: CountdownList.PreviewFixtures?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                goalSummary
                CountdownList(controller: controller, plan: plan, navigation: navigation, previewFixtures: previewFixtures)
                if controller.errorMessage != nil {
                    ControllerErrorNotice(controller: controller)
                }
            }
            .frame(maxWidth: FocusDesign.pageWidth)
            .padding(FocusDesign.Space.page)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("plan.content")
    }

    private var goalSummary: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            HStack {
                Text(L10n.text("每日目标", "Daily goal")).font(.headline)
                Spacer()
                Button(controller.snapshot.dailyGoal == nil ? L10n.text("设置", "Set up") : L10n.text("编辑", "Edit")) {
                    navigation.showGoalEditor()
                }
                .help(controller.snapshot.dailyGoal == nil ? L10n.text("设置每日目标", "Set daily goal") : L10n.text("编辑每日目标", "Edit goal"))
                .accessibilityIdentifier("plan.editGoal")
            }
            FocusSurface {
                HStack(alignment: .center, spacing: FocusDesign.Space.section) {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                        if let goal = controller.snapshot.dailyGoal, goal.isEnabled {
                            Text(FocusPresentation.shortDuration(goal.targetSeconds))
                                .font(.system(size: 24, weight: .semibold)).monospacedDigit()
                            scope(goal).font(FocusDesign.detail).foregroundStyle(.secondary)
                                .lineLimit(2)
                        } else {
                            Text(controller.snapshot.dailyGoal == nil ? L10n.text("未设置", "Not set") : L10n.text("已停用", "Off"))
                                .font(.body.weight(.medium))
                            if let goal = controller.snapshot.dailyGoal {
                                let target = FocusPresentation.shortDuration(goal.targetSeconds)
                                scope(goal, leading: L10n.text("已设目标 \(target) · ", "Goal \(target) · "))
                                    .font(FocusDesign.detail).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        if let goal = controller.snapshot.dailyGoal {
                            let floor = FocusPresentation.shortDuration(goal.floorSeconds)
                            Text(L10n.text("保底 \(floor)", "Minimum \(floor)"))
                                .font(FocusDesign.detail).foregroundStyle(.secondary)
                        }
                        Text(String(format: L10n.text("收工 %02d:%02d", "Wrap up at %02d:%02d"), controller.snapshot.endOfDayMinutes / 60,
                                    controller.snapshot.endOfDayMinutes % 60))
                            .font(FocusDesign.detail).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let goal = controller.snapshot.dailyGoal, goal.isEnabled {
                        SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                            let total = goal.duration(snapshot: controller.snapshot, on: now, now: now)
                            VStack(alignment: .trailing, spacing: FocusDesign.Space.control) {
                                Text(L10n.text("今日计入", "Toward goal today")).font(.caption).foregroundStyle(.secondary)
                                Text(FocusPresentation.shortDuration(total))
                                    .font(FocusDesign.detail).monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    /// “全部分类”不是分类，不带色点；指定分类时各带色点。
    @ViewBuilder private func scope(_ goal: DailyGoal, leading: String = "") -> some View {
        if let ids = goal.categoryIDs {
            CategoryScopeText(categories: controller.snapshot.categories.filter { ids.contains($0.id) }, leading: leading)
                .accessibilityIdentifier("plan.goalScope")
        } else {
            Text(leading + L10n.text("全部分类", "All categories"))
        }
    }
}
