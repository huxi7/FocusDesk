/**
 * [INPUT]: 依赖 FocusDesign、逐日汇总、片段洞察与工作区时区。
 * [OUTPUT]: 提供七日片段时间带、片段均值和最长片段。
 * [POS]: 将详情的分段表达扩展到概览；空白只表示没有记录。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewRhythm: View {
    let summary: ReviewSummary
    let insights: ReviewInsights
    let zone: TimeZone
    let select: (Date) -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                HStack(spacing: FocusDesign.Space.section) {
                    statistic("片段数", value: "\(insights.segmentCount) 段")
                    statistic("平均片段", value: duration(insights.averageSegment))
                    statistic("最长片段", value: duration(insights.longestSegment))
                    Spacer(minLength: 0)
                }
                .help("片段长度按所选时段裁切；跨午夜的同一个片段只计一次。")
                VStack(spacing: FocusDesign.Space.control) {
                    HStack {
                        Text("零点")
                        Spacer()
                        Text("次日零点")
                    }.font(.caption2).foregroundStyle(.tertiary).padding(.leading, 66).padding(.trailing, 76)
                    ForEach(summary.days) { day in
                        dayRow(day)
                    }
                }
                Text("每行代表一个完整日，色块为专注片段；空白表示未记录时间。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } label: { Text("专注节奏").font(.headline) }
    }

    private func statistic(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        insights.segmentCount == 0 ? "—" : FocusPresentation.shortDuration(seconds)
    }

    private func dayRow(_ day: ReviewDay) -> some View {
        let interval = TimeMath.calendar(timeZone: zone).dateInterval(of: .day, for: day.date)!
        let spans = insights.spans.filter { $0.id.day == day.date }
        return Button { select(day.date) } label: {
            HStack(spacing: FocusDesign.Space.row) {
                Text(FocusPresentation.dayLabel(day.date, timeZone: zone, format: "E M/d"))
                    .font(.caption).foregroundStyle(.secondary).frame(width: 54, alignment: .leading)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.04))
                        ForEach(spans) { span in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.accentColor.opacity(0.8))
                                .frame(width: max(1, geometry.size.width * span.end.timeIntervalSince(span.start) / interval.duration), height: 14)
                                .offset(x: geometry.size.width * span.start.timeIntervalSince(interval.start) / interval.duration)
                                .help("\(span.title) · \(time(span.start)) — \(time(span.end)) · \(TimeMath.formatDuration(span.end.timeIntervalSince(span.start)))")
                        }
                        if spans.isEmpty {
                            Text(day.isFuture ? "未到" : "未记录").font(.caption2).foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }.frame(height: 24)
                Text(day.total > 0 ? FocusPresentation.shortDuration(day.total) : "—")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(day.isFuture)
        .accessibilityLabel("\(FocusPresentation.dayLabel(day.date, timeZone: zone))，\(spans.count) 段，\(TimeMath.formatDuration(day.total))")
        .accessibilityHint("查看当天记录")
        .accessibilityIdentifier("review.rhythm.\(CalendarDay(day.date, timeZone: zone).storageValue)")
    }

    private func time(_ date: Date) -> String {
        FocusPresentation.dayLabel(date, timeZone: zone, format: "M/d HH:mm")
    }
}
