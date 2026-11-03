/**
 * [INPUT]: 依赖 FocusDesign、每日目标、倒计时列表和统一导航。
 * [OUTPUT]: 提供同一页面中的目标摘要、倒计时浏览与编辑入口。
 * [POS]: 工作台的计划内容页；不创建窗口，不持有编辑草稿。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct PlanView: View {
    @Bindable var controller: SessionController
    let plan: FocusPlanController
    @Bindable var navigation: WorkbenchNavigation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                goalSummary
                CountdownList(controller: controller, plan: plan, navigation: navigation)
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
                Text("每日目标").font(.headline)
                Spacer()
                Button(controller.snapshot.dailyGoal == nil ? "设置" : "编辑") {
                    navigation.showGoalEditor()
                }.accessibilityIdentifier("plan.editGoal")
            }
            FocusSurface {
                HStack(alignment: .center, spacing: FocusDesign.Space.section) {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                        if let goal = controller.snapshot.dailyGoal, goal.isEnabled {
                            Text(TimeMath.formatDuration(goal.targetSeconds))
                                .font(.system(size: 26, weight: .semibold)).monospacedDigit()
                            Text(scope(goal)).font(.callout).foregroundStyle(.secondary)
                        } else {
                            Text("未启用").font(.title3.weight(.medium))
                            Text("设置每天希望投入的专注时长。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let goal = controller.snapshot.dailyGoal, goal.isEnabled {
                        SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                            let total = goal.duration(snapshot: controller.snapshot, on: now, now: now)
                            VStack(alignment: .trailing, spacing: FocusDesign.Space.control) {
                                Text("今日计入目标").font(.caption).foregroundStyle(.secondary)
                                Text(FocusPresentation.shortDuration(total))
                                    .font(.callout.weight(.medium)).monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    private func scope(_ goal: DailyGoal) -> String {
        guard let ids = goal.categoryIDs else { return "统计全部专注" }
        return controller.snapshot.categories.filter { ids.contains($0.id) }.map(\.name).joined(separator: "、")
    }
}
