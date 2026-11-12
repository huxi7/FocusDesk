/**
 * [INPUT]: 依赖 FocusDesign、七日汇总、片段洞察、DayBoundary、Swift Charts 与回顾导航。
 * [OUTPUT]: 累计与日均并列，日投入与节奏各占整行；七个固定图表槽位显示所选日期。
 * [POS]: 区块按可见区域创建；分配区独立响应宽度，日期和事项点击进入记录页。
 *        每日投入柱形与节奏时间带旁没有分类名，保留系统强调色；只有分配区按分类着色。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Charts
import SwiftUI

struct ReviewOverview: View {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            content(now: controller.now)
        }
    }

    private func content(now: Date) -> some View {
        let summary = ReviewSummary(snapshot: controller.snapshot, period: navigation.period, filter: navigation.filter, now: now)
        let insights = ReviewInsights(snapshot: controller.snapshot, summary: summary, filter: navigation.filter, now: now)
        let boundary = DayBoundary(controller.snapshot)
        let zone = boundary.timeZone
        let elapsedDays = summary.days.filter { !$0.isFuture }.count
        let dailyAverage = summary.total / Double(max(1, elapsedDays))
        let activeDays = summary.days.filter { $0.total > 0 }.count
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                if let first = summary.days.first, let last = summary.days.last {
                    Text(dateRange(from: first.date, through: last.date, zone: zone))
                        .font(.headline)
                }
                summaryHeader(summary: summary, insights: insights, average: dailyAverage,
                              activeDays: activeDays, elapsedDays: elapsedDays)
                if insights.segmentCount == 0 {
                    ContentUnavailableView("当前时段暂无记录", systemImage: "clock",
                                           description: Text("所选时段与分类内没有已确认的专注片段。"))
                        .frame(maxWidth: .infinity)
                } else {
                    GroupBox {
                        DailyReviewChart(days: summary.days, boundary: boundary, now: now) {
                            navigation.showDay($0)
                        }.frame(height: 210)
                    } label: { Text("每日投入").font(.headline) }
                    ReviewRhythm(summary: summary, insights: insights, boundary: boundary) { navigation.showDay($0) }
                    ReviewDistribution(summary: summary, insights: insights, snapshot: controller.snapshot,
                                       select: { sessionID, date in
                        navigation.showDay(date, sessionID: sessionID)
                    })
                }
            }
            .frame(maxWidth: 1200)
            .padding(FocusDesign.Space.page)
            .frame(maxWidth: .infinity)
        }
    }

    private func summaryHeader(summary: ReviewSummary, insights: ReviewInsights, average: TimeInterval,
                               activeDays: Int, elapsedDays: Int) -> some View {
        FocusSurface {
            HStack(alignment: .top, spacing: FocusDesign.Space.section) {
                metric("累计专注", seconds: summary.total, weight: .semibold, id: "review.total") {
                    Text(comparison(total: summary.total, previous: insights.previousTotal))
                        .help("上一同期：\(FocusPresentation.shortDuration(insights.previousTotal))")
                }
                metric("日均投入", seconds: average, weight: .medium, id: "review.average") {
                    Text("已过 \(elapsedDays) 天，\(activeDays) 天有记录")
                        .accessibilityIdentifier("review.activeDays")
                        .help("按已到日期平均，包含未记录的日期。")
                }
            }
        }
    }

    private func metric<Caption: View>(_ title: String, seconds: TimeInterval, weight: Font.Weight,
                                       id: String, @ViewBuilder caption: () -> Caption) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(FocusPresentation.shortDuration(seconds))
                .font(.system(size: 24, weight: weight)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityIdentifier(id)
            caption().font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
    let boundary: DayBoundary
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
    private var zone: TimeZone { boundary.timeZone }
    private func isToday(_ day: ReviewDay) -> Bool { boundary.day(containing: day.date) == boundary.day(containing: now) }

    var body: some View {
        let columns = Array(days.enumerated())
        let axisValues = days.indices.map(String.init)
        Chart {
            ForEach(columns, id: \.offset) { index, day in
                BarMark(x: .value("日期", String(index)), y: .value("小时", day.total / 3600), width: .fixed(22))
                    .foregroundStyle(Color.accentColor)
                    .cornerRadius(4)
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
        }
        .chartXScale(domain: axisValues)
        .chartYScale(domain: 0...(ceiling * 1.12))
        .chartXAxis {
            AxisMarks(values: axisValues) { value in
                AxisValueLabel {
                    if let index = value.as(String.self).flatMap(Int.init), days.indices.contains(index) {
                        let day = days[index]
                        VStack(spacing: FocusDesign.Space.tight) {
                            Text(isToday(day) ? "今天" : FocusPresentation.dayLabel(day.date, timeZone: zone, format: "EEE"))
                                .fontWeight(isToday(day) ? .semibold : .regular)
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
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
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
                        ForEach(columns, id: \.offset) { _, day in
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

    private func key(_ day: ReviewDay) -> String { boundary.day(containing: day.date).storageValue }

    private func durationLabel(_ day: ReviewDay) -> String {
        day.total > 0 ? FocusPresentation.shortDuration(day.total) : (day.isFuture ? "未到" : "未记录")
    }

    private func axisLabel(_ hours: Double) -> String {
        if hours == 0 { return "0" }
        if hours < 1 { return "\(Int(hours * 60))分" }
        return "\(hours.formatted(.number.precision(.fractionLength(0...1))))时"
    }
}
