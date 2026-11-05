/**
 * [INPUT]: 依赖逐日片段、小时投入峰值、工作区时区与 SwiftUI Layout。
 * [OUTPUT]: 提供带时刻刻度的七日时间带、片段摘要与投入最多的时段。
 * [POS]: 固定七个日期槽位；布局只定位现有子视图，日期和文字在布局外生成。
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
                    ForEach(Array(summary.days.enumerated()), id: \.offset) { index, day in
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
        let ticks = [0, 6, 12, 18, 24].map { hour in
            let date = hour == 24 ? interval.end : calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day.date) ?? interval.start
            return (hour: hour, position: date.timeIntervalSince(interval.start) / interval.duration,
                    label: String(format: "%02d", hour))
        }
        let bands = spans.map { span in
            (span: span, help: "\(span.title) · \(time(span.start)) — \(time(span.end)) · \(TimeMath.formatDuration(span.end.timeIntervalSince(span.start)))")
        }
        return Button { select(day.date) } label: {
            HStack(alignment: .bottom, spacing: FocusDesign.Space.control) {
                Text(FocusPresentation.dayLabel(day.date, timeZone: zone, format: "E M/d"))
                    .font(.caption).foregroundStyle(.secondary).frame(width: 54, alignment: .leading)
                    .frame(height: 20)
                RhythmBandLayout(showScale: showScale) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.04))
                    ForEach(ticks, id: \.hour) { tick in
                        Rectangle().fill(Color.secondary.opacity(0.16))
                            .layoutValue(key: RhythmElement.self, value: .tick(tick.position))
                        if showScale {
                            Text(tick.label).font(.caption2).foregroundStyle(.tertiary)
                                .layoutValue(key: RhythmElement.self, value: .label(tick.position))
                        }
                    }
                    ForEach(bands, id: \.span.id) { band in
                        RoundedRectangle(cornerRadius: 2).fill(Color.accentColor)
                            .help(band.help)
                            .layoutValue(key: RhythmElement.self, value: .span(
                                start: band.span.start.timeIntervalSince(interval.start) / interval.duration,
                                length: band.span.end.timeIntervalSince(band.span.start) / interval.duration))
                    }
                    if spans.isEmpty {
                        Text(day.isFuture ? "未到" : "未记录").font(.caption2).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                    }
                }.frame(maxWidth: .infinity)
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

// MARK: - 时间带布局

private enum RhythmElement: LayoutValueKey {
    case background
    case tick(Double)
    case label(Double)
    case span(start: Double, length: Double)

    static let defaultValue = RhythmElement.background
}

private struct RhythmBandLayout: Layout {
    let showScale: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: showScale ? 36 : 20)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let bandY: CGFloat = showScale ? 16 : 0
        for subview in subviews {
            let frame: CGRect
            switch subview[RhythmElement.self] {
            case .background:
                frame = CGRect(x: 0, y: bandY, width: bounds.width, height: 20)
            case .tick(let position):
                frame = CGRect(x: min(bounds.width - 0.5, bounds.width * position), y: bandY, width: 0.5, height: 20)
            case .label(let position):
                let x = min(max(0, bounds.width * position - 10), max(0, bounds.width - 20))
                frame = CGRect(x: x, y: 0, width: 20, height: 16)
            case .span(let start, let length):
                frame = CGRect(x: bounds.width * start, y: bandY + 5, width: max(2, bounds.width * length), height: 10)
            }
            subview.place(at: CGPoint(x: bounds.minX + frame.midX, y: bounds.minY + frame.midY),
                          anchor: .center, proposal: ProposedViewSize(frame.size))
        }
    }
}
