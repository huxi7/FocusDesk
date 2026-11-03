/**
 * [INPUT]: 依赖 FocusDesign、七日汇总、片段洞察、Swift Charts 与回顾导航。
 * [OUTPUT]: 提供自适应概览，组合趋势、同期对比、节奏与投入分配。
 * [POS]: 页面只组织只读数据；日期和事项点击进入既有记录页。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Charts
import SwiftUI

struct ReviewOverview: View {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    @ViewState private var wideLayout = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let _ = context.date
            content(now: controller.now)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 800 } action: { wideLayout = $0 }
    }

    private func content(now: Date) -> some View {
        let summary = ReviewSummary(snapshot: controller.snapshot, period: navigation.period, filter: navigation.filter, now: now)
        let insights = ReviewInsights(snapshot: controller.snapshot, summary: summary, filter: navigation.filter, now: now)
        let zone = FocusPresentation.timeZone(for: controller.snapshot)
        let elapsedDays = summary.days.filter { !$0.isFuture }.count
        let dailyAverage = summary.total / Double(max(1, elapsedDays))
        let activeDays = summary.days.filter { $0.total > 0 }.count
        return ScrollView {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                HStack(alignment: .firstTextBaseline) {
                    if let first = summary.days.first, let last = summary.days.last {
                        Text(dateRange(from: first.date, through: last.date, zone: zone))
                            .font(.headline)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: wideLayout ? 4 : 2), spacing: FocusDesign.Space.row) {
                    metric("累计专注", value: FocusPresentation.shortDuration(summary.total),
                           detail: comparison(total: summary.total, previous: insights.previousTotal), id: "review.total")
                        .help("与前一周相同日期范围及截止时刻比较；分类范围保持一致。")
                    metric("日均投入", value: FocusPresentation.shortDuration(dailyAverage),
                           detail: "日均包含未记录的日期", id: "review.average")
                    metric("活跃天数", value: "\(activeDays) / \(elapsedDays) 天",
                           detail: "有已确认专注片段的日期", id: "review.activeDays")
                    metric("专注事项", value: "\(insights.tasks.count) 项",
                           detail: "共 \(insights.segmentCount) 个专注片段", id: "review.taskCount")
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        DailyReviewChart(days: summary.days, average: dailyAverage, zone: zone, now: now) {
                            navigation.showDay($0)
                        }.frame(height: 210)
                        Text("虚线为日均 · 点选日期查看记录")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } label: { Text("每日投入").font(.headline) }
                ReviewRhythm(summary: summary, insights: insights, zone: zone) { navigation.showDay($0) }
                ReviewDistribution(summary: summary, insights: insights, snapshot: controller.snapshot,
                                   wide: wideLayout, select: { task in
                    navigation.showDay(task.latestDate, sessionID: task.id)
                })
            }
            .frame(maxWidth: 1200)
            .padding(FocusDesign.Space.page)
            .frame(maxWidth: .infinity)
        }
    }

    private func metric(_ title: String, value: String, detail: String, id: String) -> some View {
        FocusSurface {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Text(value).font(.system(size: 25, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8).accessibilityIdentifier(id)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .frame(height: 30, alignment: .topLeading)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func comparison(total: TimeInterval, previous: TimeInterval) -> String {
        guard previous > 0 else { return "上一同期无记录" }
        let change = (total - previous) / previous * 100
        if abs(change) < 0.5 { return "与上一同期基本持平" }
        let number = abs(change).formatted(.number.precision(.fractionLength(0)))
        return "较上一同期 \(change > 0 ? "增加" : "减少") \(number)%"
    }

    private func dateRange(from first: Date, through last: Date, zone: TimeZone) -> String {
        let calendar = TimeMath.calendar(timeZone: zone)
        let sameYear = calendar.component(.year, from: first) == calendar.component(.year, from: last)
        let start = FocusPresentation.dayLabel(first, timeZone: zone, format: "yyyy年M月d日")
        let end = FocusPresentation.dayLabel(last, timeZone: zone, format: sameYear ? "M月d日" : "yyyy年M月d日")
        return "\(start) — \(end)"
    }
}

private struct DailyReviewChart: View {
    let days: [ReviewDay]
    let average: TimeInterval
    let zone: TimeZone
    let now: Date
    let select: (Date) -> Void
    @ViewState private var hoveredDate: Date?

    private var largestHours: Double { max(0.5, (days.map(\.total).max() ?? 0) / 3600) }
    private var tickHours: Double {
        if largestHours > 8 { return ceil(largestHours / 4) }
        if largestHours > 4 { return 2 }
        return largestHours > 2 ? 1 : 0.5
    }
    private var ceiling: Double { ceil(largestHours / tickHours) * tickHours }
    private var calendar: Calendar { TimeMath.calendar(timeZone: zone) }

    var body: some View {
        Chart {
            ForEach(days) { day in
                BarMark(x: .value("日期", key(day)), y: .value("小时", day.total / 3600), width: .ratio(0.48))
                    .foregroundStyle(Color.accentColor.opacity(isEmphasized(day) ? 1 : 0.72))
                    .cornerRadius(3)
                    .annotation(position: .top) {
                        if hoveredDate == day.date && day.total > 0 {
                            Text(TimeMath.formatDuration(day.total))
                                .font(.caption).foregroundStyle(.primary).monospacedDigit()
                        } else if day.total == 0 {
                            Text(day.isFuture ? "未到" : "未记录")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel(FocusPresentation.dayLabel(day.date, timeZone: zone))
                    .accessibilityValue(durationLabel(day))
            }
            if average > 0 {
                RuleMark(y: .value("日均小时", average / 3600))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .accessibilityLabel("日均专注")
                    .accessibilityValue(FocusPresentation.shortDuration(average))
            }
        }
        .chartXScale(domain: days.map(key))
        .chartYScale(domain: 0...(ceiling * 1.12))
        .chartXAxis {
            AxisMarks(values: days.map(key)) { value in
                AxisValueLabel {
                    if let dateKey = value.as(String.self), let day = days.first(where: { key($0) == dateKey }) {
                        VStack(spacing: FocusDesign.Space.tight) {
                            Text(calendar.isDate(day.date, inSameDayAs: now) ? "今天" : FocusPresentation.dayLabel(day.date, timeZone: zone, format: "EEE"))
                                .fontWeight(calendar.isDate(day.date, inSameDayAs: now) ? .semibold : .regular)
                            Text(FocusPresentation.dayLabel(day.date, timeZone: zone, format: "M/d"))
                                .font(.caption2)
                        }
                        .foregroundStyle(day.isFuture ? Color.secondary.opacity(0.6) : Color.secondary)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .stride(by: tickHours)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(Color.secondary.opacity(0.28))
                AxisValueLabel {
                    if let hours = value.as(Double.self) { Text(axisLabel(hours)) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    HStack(spacing: 0) {
                        ForEach(days) { day in
                            Button { select(day.date) } label: {
                                Color.clear.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).disabled(day.isFuture)
                            .onHover { hovering in
                                if hovering { hoveredDate = day.date }
                                else if hoveredDate == day.date { hoveredDate = nil }
                            }
                            .help("\(FocusPresentation.dayLabel(day.date, timeZone: zone)) · \(durationLabel(day))")
                            .accessibilityLabel("\(FocusPresentation.dayLabel(day.date, timeZone: zone))，\(durationLabel(day))")
                            .accessibilityHint("查看当天记录")
                            .accessibilityIdentifier("review.day.\(key(day))")
                        }
                    }
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
    }

    private func key(_ day: ReviewDay) -> String { CalendarDay(day.date, timeZone: zone).storageValue }

    private func isEmphasized(_ day: ReviewDay) -> Bool {
        hoveredDate == day.date || calendar.isDate(day.date, inSameDayAs: now)
    }

    private func durationLabel(_ day: ReviewDay) -> String {
        day.total > 0 ? FocusPresentation.shortDuration(day.total) : (day.isFuture ? "未到" : "未记录")
    }

    private func axisLabel(_ hours: Double) -> String {
        if hours == 0 { return "0" }
        if hours < 1 { return "\(Int(hours * 60))分" }
        return "\(hours.formatted(.number.precision(.fractionLength(0...1))))时"
    }
}
