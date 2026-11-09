/**
 * [INPUT]: 依赖逐日片段、小时投入峰值、DayBoundary 与 SwiftUI Layout。
 * [OUTPUT]: 提供带时刻刻度的七日时间带、片段摘要与投入最多的时段。
 * [POS]: 固定七个日期槽位；每条时间带从日界到次日日界，刻度标真实钟点。布局只定位现有子视图，日期和文字在布局外生成。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewRhythm: View {
    let summary: ReviewSummary
    let insights: ReviewInsights
    let boundary: DayBoundary
    let select: (Date) -> Void

    private var zone: TimeZone { boundary.timeZone }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.row) {
                    Text("\(insights.segmentCount) 个片段")
                    Text("平均 \(duration(insights.averageSegment))")
                    Spacer(minLength: 0)
                }.font(.caption).foregroundStyle(.secondary)
                    .help("片段按所选时段裁切；跨日界的同一个片段只计一次。最长片段 \(duration(insights.longestSegment))。")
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
        let interval = boundary.interval(containing: day.date)
        let spans = insights.spans.filter { $0.id.day == day.date }
        let ticks = Self.ticks(in: interval, boundary: boundary)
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
        .accessibilityIdentifier("review.rhythm.\(boundary.day(containing: day.date).storageValue)")
    }

    private func time(_ date: Date) -> String {
        FocusPresentation.dayLabel(date, timeZone: zone, format: "M/d HH:mm")
    }

    /// 每隔 6 小时一条刻度，从日界到次日日界；按真实钟点定位，夏令时日的间距随实际时长变化。
    /// 标签取真实钟点；只有午夜日界的末端标 24。
    static func ticks(in interval: DateInterval, boundary: DayBoundary) -> [(hour: Int, position: Double, label: String)] {
        let day = boundary.day(containing: interval.start)
        return [0, 6, 12, 18, 24].map { offset in
            let clock = boundary.startHour + offset
            let date: Date
            switch offset {
            case 0: date = interval.start
            case 24: date = interval.end
            // 超过 24 点的刻度落在次日公历日期。
            default: date = boundary.instant(hour: clock % 24, on: clock < 24 ? day : day.adding(days: 1))
            }
            return (hour: offset, position: date.timeIntervalSince(interval.start) / interval.duration,
                    label: String(format: "%02d", offset == 24 && boundary.startHour == 0 ? 24 : clock % 24))
        }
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
