/**
 * [INPUT]: 依赖 FocusDesign、共享快照、每日目标、DayBoundary 的统计日、窗口导航、CategoryScopeText
 *          与 RitualRule 的手动收束资格。
 * [OUTPUT]: 提供今日总投入、分类目标进度与静态倒计时行；目标的分类范围各带色点，同属一段可换行文字。
 *           外壳提供收束动作且规则允许时，今日目标卡显示“收束今天”入口。
 * [POS]: 浮窗展示当前事实；目标与日期编辑统一进入工作台计划页。
 *        收束入口只发出意图，仪式面板由外壳呈现。入口位于目标动作左侧，“调整目标”保持在行尾不移动。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct TodayGoalPanel: View {
    @Bindable var controller: SessionController
    let editGoal: () -> Void
    let openToday: () -> Void
    /// 外壳提供的收束动作；nil 时入口不出现。
    var wrapUpToday: (() -> Void)? = nil

    var body: some View {
        SessionTimeView(controller: controller, refreshIdleDate: true) { now in
            let goal = controller.snapshot.dailyGoal.flatMap { $0.isEnabled ? $0 : nil }
            let total = TimeMath.summary(snapshot: controller.snapshot, on: now, now: now).total
            let wrapUp = Self.wrapUpAction(wrapUpToday, snapshot: controller.snapshot, todayTotal: total, now: now)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("今日专注", action: openToday)
                        .buttonStyle(.plain).font(.subheadline.weight(.medium)).help("查看当天记录")
                    Spacer()
                    Text(TimeMath.formatDuration(total)).monospacedDigit()
                        .accessibilityIdentifier("goal.todayTotal")
                }
                if let goal {
                    let goalTotal = goal.duration(snapshot: controller.snapshot, on: now, now: now)
                    ProgressView(value: goal.progress(for: goalTotal))
                        .progressViewStyle(.linear)
                        .accessibilityLabel("每日目标")
                        .accessibilityValue("\(scope(goal))，\(TimeMath.formatDuration(goalTotal))，目标 \(TimeMath.formatDuration(goal.targetSeconds))")
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("目标 \(TimeMath.formatDuration(goal.targetSeconds))" + (goalTotal >= goal.targetSeconds ? " · 已达成" : ""))
                            if goal.categoryIDs != nil {
                                CategoryScopeText(categories: scopeCategories(goal),
                                                  trailing: " · \(TimeMath.formatDuration(goalTotal))")
                                    .lineLimit(2)
                                    .help(scope(goal))
                                    .accessibilityIdentifier("goal.scope")
                            }
                        }
                        Spacer(minLength: 8)
                        wrapUpEntry(wrapUp)
                        Button("调整目标", action: editGoal).buttonStyle(.borderless)
                            .accessibilityIdentifier("goal.edit")
                    }.font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Button("设置每日目标…", action: editGoal).buttonStyle(.borderless)
                            .accessibilityIdentifier("goal.edit")
                        Spacer(minLength: 8)
                        wrapUpEntry(wrapUp)
                    }.font(.caption)
                }
            }
        }
    }

    // MARK: - 收束今天

    /// 入口的显示条件：外壳提供了动作，且今天有专注、未收束、没有未结束的记录。
    /// todayTotal 沿用卡片已经算好的今日总量，不另扫描历史。
    static func wrapUpAction(_ action: (() -> Void)?, snapshot: WorkspaceSnapshot,
                             todayTotal: TimeInterval, now: Date) -> (() -> Void)? {
        guard let action, RitualRule.allowsManualWrapUp(snapshot: snapshot, todayTotal: todayTotal, now: now) else { return nil }
        return action
    }

    /// 安静的文字入口，字号与相邻的目标动作一致；没有目标时也在同一位置出现。
    @ViewBuilder
    private func wrapUpEntry(_ action: (() -> Void)?) -> some View {
        if let action {
            Button("收束今天", action: action).buttonStyle(.borderless)
                .fixedSize().accessibilityIdentifier("goal.wrapUp")
        }
    }

    private func scope(_ goal: DailyGoal) -> String {
        guard goal.categoryIDs != nil else { return "全部专注" }
        return scopeCategories(goal).map(\.name).joined(separator: "、")
    }

    /// 目标范围内的分类，沿用快照顺序；全部分类时为空。
    private func scopeCategories(_ goal: DailyGoal) -> [CategoryRecord] {
        guard let ids = goal.categoryIDs else { return [] }
        return controller.snapshot.categories.filter { ids.contains($0.id) }
    }
}

struct CountdownPreview: View {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    let openDates: () -> Void

    private var pinned: [CountdownRecord] {
        Array(controller.snapshot.countdowns.filter { $0.isPinned && !$0.isArchived }
            .sorted { $0.targetDay < $1.targetDay }.prefix(2))
    }

    var body: some View {
        if !pinned.isEmpty {
            VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.row) {
                HStack {
                    Text("倒计时").font(.subheadline.weight(.medium))
                    Spacer()
                    Button("查看全部") {
                        navigation.showPlan()
                        openDates()
                    }
                    .buttonStyle(.borderless).font(.caption)
                    .help("查看全部倒计时").accessibilityIdentifier("countdown.open")
                }
                SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                    let zone = FocusPresentation.timeZone(for: controller.snapshot)
                    let today = DayBoundary(controller.snapshot).day(containing: now)
                    VStack(spacing: FocusDesign.PanelSpace.group) {
                        ForEach(pinned) { record in
                            let targetDate = FocusPresentation.dayLabel(record.targetDay.date(in: zone), timeZone: zone,
                                format: record.targetDay.year == today.year ? "M月d日" : "yyyy年M月d日")
                            Button {
                                navigation.showCountdownEditor(record)
                                openDates()
                            } label: {
                                HStack(alignment: .center, spacing: FocusDesign.PanelSpace.group) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(record.title).font(.callout.weight(.medium)).lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(targetDate).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    remainingDays(record.remainingDays(on: today))
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("编辑\(record.title)")
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(record.title)
                            .accessibilityValue("\(targetDate)，\(record.remainingLabel(on: today))")
                            .accessibilityHint("编辑倒计时")
                            .accessibilityIdentifier("countdown.preview.\(record.id.uuidString)")
                        }
                    }
                }
            }
        }
    }

    private func remainingDays(_ days: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if days == 0 {
                Text("今天").font(.system(size: 22, weight: .medium))
            } else {
                if days < 0 { Text("已过").font(.caption).foregroundStyle(.secondary) }
                Text("\(abs(days))").font(.system(size: 26, weight: .medium, design: .rounded)).monospacedDigit()
                Text(days > 0 ? "天后" : "天").font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
}
