/**
 * [INPUT]: 依赖 L10n 的中英文文案、FocusDesign、共享快照、每日目标、DayBoundary 的统计日、窗口导航、HeroDuration 与 CategoryScopeText。
 * [OUTPUT]: 提供今日总投入、分类目标进度与静态倒计时行；目标的分类范围各带色点，同属一段可换行文字。
 * [POS]: 浮窗展示当前事实；目标与日期编辑统一进入工作台计划页。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct TodayGoalPanel: View {
    @Bindable var controller: SessionController
    let editGoal: () -> Void
    let openToday: () -> Void

    var body: some View {
        SessionTimeView(controller: controller, refreshIdleDate: true) { now in
            let goal = controller.snapshot.dailyGoal.flatMap { $0.isEnabled ? $0 : nil }
            let total = TimeMath.summary(snapshot: controller.snapshot, on: now, now: now).total
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button(L10n.text("今日专注", "Focus today"), action: openToday)
                        .buttonStyle(.plain).font(.subheadline.weight(.medium)).help(L10n.text("查看当天记录", "View today’s sessions"))
                    Spacer()
                    Text(TimeMath.formatDuration(total)).monospacedDigit()
                        .accessibilityIdentifier("goal.todayTotal")
                }
                if let goal {
                    let goalTotal = goal.duration(snapshot: controller.snapshot, on: now, now: now)
                    let counted = TimeMath.formatDuration(goalTotal)
                    let target = TimeMath.formatDuration(goal.targetSeconds)
                    ProgressView(value: goal.progress(for: goalTotal))
                        .progressViewStyle(.linear)
                        .accessibilityLabel(L10n.text("每日目标", "Daily goal"))
                        .accessibilityValue(L10n.text("\(scope(goal))，\(counted)，目标 \(target)",
                                                      "\(scope(goal)), \(counted) of \(target)"))
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            let reached = goalTotal >= goal.targetSeconds ? L10n.text(" · 已达成", " · Reached") : ""
                            Text(L10n.text("目标 \(target)", "Goal \(target)") + reached)
                            if goal.categoryIDs != nil {
                                CategoryScopeText(categories: scopeCategories(goal), trailing: " · \(counted)")
                                    .lineLimit(2)
                                    .help(scope(goal))
                                    .accessibilityIdentifier("goal.scope")
                            }
                        }
                        Spacer(minLength: 8)
                        Button(L10n.text("调整目标", "Edit goal"), action: editGoal).buttonStyle(.borderless)
                            .fixedSize()
                            .accessibilityIdentifier("goal.edit")
                    }.font(.caption).foregroundStyle(.secondary)
                } else {
                    Button(L10n.text("设置每日目标…", "Set daily goal…"), action: editGoal).buttonStyle(.borderless)
                        .font(.caption)
                        .accessibilityIdentifier("goal.edit")
                }
            }
        }
    }

    private func scope(_ goal: DailyGoal) -> String {
        guard goal.categoryIDs != nil else { return L10n.text("全部专注", "All focus time") }
        return scopeCategories(goal).map(\.name).joined(separator: L10n.text("、", ", "))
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
                    Text(L10n.text("倒计时", "Countdowns")).font(.subheadline.weight(.medium))
                    Spacer()
                    Button(L10n.text("查看全部", "View all")) {
                        navigation.showPlan()
                        openDates()
                    }
                    .buttonStyle(.borderless).font(.caption)
                    .help(L10n.text("查看全部倒计时", "View all countdowns")).accessibilityIdentifier("countdown.open")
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
                                    remainingDays(record, today: today)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(L10n.text("编辑\(record.title)", "Edit “\(record.title)”"))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(record.title)
                            .accessibilityValue(targetDate + L10n.text("，", ", ") + record.remainingLabel(on: today))
                            .accessibilityHint(L10n.text("编辑倒计时", "Edit countdown"))
                            .accessibilityIdentifier("countdown.preview.\(record.id.uuidString)")
                        }
                    }
                }
            }
        }
    }

    private func remainingDays(_ record: CountdownRecord, today: CalendarDay) -> some View {
        let days = record.remainingDays(on: today)
        return Group {
            if days == 0 {
                Text(L10n.text("今天", "Today")).font(.system(size: 22, weight: .medium))
            } else {
                let label = L10n.text(days > 0 ? "\(days) 天后" : "已过 \(-days) 天",
                                      record.remainingLabel(on: today))
                Text(HeroDuration.styled(label, digitSize: 26))
            }
        }
        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
}
