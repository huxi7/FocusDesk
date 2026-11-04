/**
 * [INPUT]: 依赖逐日片段、小时投入峰值与工作区时区。
 * [OUTPUT]: 提供带时刻刻度的七日时间带、片段摘要与投入最多的时段。
 * [POS]: 时间带只陈述已记录投入；空白与峰值不推断休息或效率。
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
            VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.row) {
                    Text("\(insights.segmentCount) 个片段")
                    Text("平均 \(duration(insights.averageSegment))")
                    Spacer(minLength: 0)
                }.font(.caption).foregroundStyle(.secondary)
                    .help("片段按所选时段裁切；跨午夜的同一个片段只计一次。最长片段 \(duration(insights.longestSegment))。")
                if let hour = insights.peakHour {
                    HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.control) {
                        Text("投入最多的时段").font(.caption).foregroundStyle(.secondary)
                        Text(String(format: "%02d:00 — %02d:00", hour, hour + 1))
                            .font(.callout.weight(.medium)).monospacedDigit()
                        Text("累计 \(FocusPresentation.shortDuration(insights.peakHourDuration))")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }.accessibilityElement(children: .combine)
                        .accessibilityIdentifier("review.peakHour")
                }
                VStack(spacing: FocusDesign.Space.row) {
                    ForEach(Array(summary.days.enumerated()), id: \.element.id) { index, day in
                        dayRow(day, showScale: index == 0)
                    }
                }
            }
        } label: { Text("专注节奏").font(.headline) }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        insights.segmentCount == 0 ? "—" : FocusPresentation.shortDuration(seconds)
    }

    private func dayRow(_ day: ReviewDay, showScale: Bool) -> some View {
        let calendar = TimeMath.calendar(timeZone: zone)
        let interval = calendar.dateInterval(of: .day, for: day.date)!
        let spans = insights.spans.filter { $0.id.day == day.date }
        let hours = [0, 6, 12, 18, 24]
        return Button { select(day.date) } label: {
            HStack(alignment: .bottom, spacing: FocusDesign.Space.control) {
                Text(FocusPresentation.dayLabel(day.date, timeZone: zone, format: "E M/d"))
                    .font(.caption).foregroundStyle(.secondary).frame(width: 54, alignment: .leading)
                    .frame(height: 20)
                GeometryReader { geometry in
                    let bandY: CGFloat = showScale ? 16 : 0
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.04))
                            .frame(height: 20).offset(y: bandY)
                        ForEach(hours, id: \.self) { hour in
                            let tick = hour == 24 ? interval.end : calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day.date) ?? interval.start
                            let x = geometry.size.width * tick.timeIntervalSince(interval.start) / interval.duration
                            Rectangle().fill(Color.secondary.opacity(0.16)).frame(width: 0.5, height: 20)
                                .offset(x: min(geometry.size.width - 0.5, x), y: bandY)
                            if showScale {
                                Text(String(format: "%02d", hour)).font(.caption2).foregroundStyle(.tertiary)
                                    .frame(width: 20)
                                    .offset(x: min(max(0, x - 10), max(0, geometry.size.width - 20)))
                            }
                        }
                        ForEach(spans) { span in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.accentColor)
                                .frame(width: max(2, geometry.size.width * span.end.timeIntervalSince(span.start) / interval.duration), height: 10)
                                .offset(x: geometry.size.width * span.start.timeIntervalSince(interval.start) / interval.duration, y: bandY + 5)
                                .help("\(span.title) · \(time(span.start)) — \(time(span.end)) · \(TimeMath.formatDuration(span.end.timeIntervalSince(span.start)))")
                        }
                        if spans.isEmpty {
                            Text(day.isFuture ? "未到" : "未记录").font(.caption2).foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity).frame(height: 20).offset(y: bandY)
                        }
                    }
                }.frame(height: showScale ? 36 : 20)
                Text(day.total > 0 ? FocusPresentation.shortDuration(day.total) : "—")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .trailing).frame(height: 20)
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
