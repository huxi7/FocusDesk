/**
 * [INPUT]: 依赖 L10n、AppLanguage、逐日片段、小时投入峰值、快照的分类、DayBoundary、CategoryColor 的分类色、ReviewHoverBubble 与 SwiftUI Layout。
 * [OUTPUT]: 提供带时刻刻度的七日时间带、片段摘要与投入最多的时段；片段几何 RhythmSpanGeometry 可脱离视图测试。
 * [POS]: 固定七个日期槽位；每条时间带从日界到次日日界，刻度标真实钟点。布局只定位现有子视图，日期和文字在布局外生成。
 *        片段取所属分类的颜色，未分类取系统灰：一眼看出哪段时间给了哪个分类，下方的投入分配就是图例。
 *        所选时段没有任何带分类的片段时，整图回落系统强调色，不显示成一片灰。
 *        悬停状态归每一行自己：指针吸附到行内最近的片段，气泡写分类、事项、起止钟点与时长；片段不重绘，只叠一圈描边。
 *        点击进入当天记录；悬停着片段时直接选中那条记录。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewRhythm: View {
    let summary: ReviewSummary
    let insights: ReviewInsights
    let snapshot: WorkspaceSnapshot
    let boundary: DayBoundary
    /// 仅供离屏渲染验收：以指定片段的悬停态出现。
    var initialHover: ReviewFocusSpan.ID?
    /// 参数是统计日与悬停中的记录；没有悬停片段时记录为 nil。
    let select: (Date, UUID?) -> Void

    private var zone: TimeZone { boundary.timeZone }

    var body: some View {
        let categories = Dictionary(snapshot.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // 时段内没有带分类的片段时，灰色不传达任何区别，回落强调色。
        let usesCategoryColor = insights.spans.contains { $0.categoryID.map { categories[$0] != nil } ?? false }
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.row) {
                    Text(L10n.text("\(insights.segmentCount) 个片段",
                                   insights.segmentCount == 1 ? "1 interval" : "\(insights.segmentCount) intervals"))
                    Text(L10n.text("平均 \(duration(insights.averageSegment))", "Average \(duration(insights.averageSegment))"))
                    Spacer(minLength: 0)
                }.font(.caption).foregroundStyle(.secondary)
                    .help(L10n.text("片段按所选时段裁切；跨日界的同一个片段只计一次。最长片段 \(duration(insights.longestSegment))。",
                                    "Only time in this period counts. Intervals spanning two days count once. The longest lasted \(duration(insights.longestSegment))."))
                if let hour = insights.peakHour {
                    HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.control) {
                        Text(L10n.text("投入最多的时段", "Peak hour")).font(.caption).foregroundStyle(.secondary)
                        Text(String(format: "%02d:00 — %02d:00", hour, hour + 1))
                            .font(.callout.weight(.medium)).monospacedDigit()
                        Text(L10n.text("累计 \(FocusPresentation.shortDuration(insights.peakHourDuration))", "\(FocusPresentation.shortDuration(insights.peakHourDuration)) total"))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }.accessibilityElement(children: .combine)
                        .accessibilityIdentifier("review.peakHour")
                }
                VStack(spacing: FocusDesign.Space.row) {
                    ForEach(Array(summary.days.enumerated()), id: \.offset) { index, day in
                        let interval = boundary.interval(containing: day.date)
                        RhythmDayRow(day: day, interval: interval,
                                     spans: insights.spans.filter { $0.id.day == day.date }.map { span in
                                         let category = span.categoryID.flatMap { categories[$0] }
                                         return RhythmSpan(span: span, categoryName: category?.name ?? L10n.text("未分类", "Uncategorized"),
                                                           colorToken: category?.colorToken,
                                                           color: usesCategoryColor ? CategoryColor.color(for: category?.colorToken) : .accentColor)
                                     },
                                     ticks: Self.ticks(in: interval, boundary: boundary), showScale: index == 0,
                                     boundary: boundary, initialHover: initialHover, select: select)
                    }
                }
            }
        } label: { Text(L10n.text("专注节奏", "Focus rhythm")).font(.headline) }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        insights.segmentCount == 0 ? "—" : FocusPresentation.shortDuration(seconds)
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

// MARK: - 单日一行

/// 片段连同它的分类呈现值。分类在页面层查一次，行内不再读快照。
private struct RhythmSpan: Identifiable {
    let span: ReviewFocusSpan
    let categoryName: String
    let colorToken: String?
    let color: Color
    var id: ReviewFocusSpan.ID { span.id }
}

/// 片段在时间带上的水平位置。布局、悬停命中与气泡共用，可脱离视图测试。
struct RhythmSpanGeometry: Equatable {
    /// 极短片段的最小宽度，保证可见。
    static let minimumWidth: CGFloat = 2
    /// 时间带高度与片段高度。
    static let bandHeight: CGFloat = 20
    static let spanHeight: CGFloat = 10
    /// 首行刻度文字占用的高度。
    static let scaleHeight: CGFloat = 16

    /// 起点与长度占统计日的比例。
    let start: Double
    let length: Double

    init(start: Date, end: Date, in interval: DateInterval) {
        self.start = start.timeIntervalSince(interval.start) / interval.duration
        length = end.timeIntervalSince(start) / interval.duration
    }

    func minX(in width: CGFloat) -> CGFloat { width * start }
    func width(in width: CGFloat) -> CGFloat { max(Self.minimumWidth, width * length) }
    func midX(in width: CGFloat) -> CGFloat { minX(in: width) + self.width(in: width) / 2 }

    /// 指针到片段的水平距离；落在片段内为 0。
    func distance(from x: CGFloat, in width: CGFloat) -> CGFloat {
        let minX = minX(in: width)
        let maxX = minX + self.width(in: width)
        return x < minX ? minX - x : max(0, x - maxX)
    }

    /// 行内离指针最近的片段；并列取较早的一段。空行返回 nil。
    static func nearest(_ spans: [RhythmSpanGeometry], to x: CGFloat, in width: CGFloat) -> Int? {
        spans.indices.min { spans[$0].distance(from: x, in: width) < spans[$1].distance(from: x, in: width) }
    }

    /// 气泡水平居中于片段，放不下时向内平移，不越出时间带。
    static func bubbleMinX(anchor: CGFloat, bubbleWidth: CGFloat, in width: CGFloat) -> CGFloat {
        max(0, min(anchor - bubbleWidth / 2, width - bubbleWidth))
    }
}

private struct RhythmDayRow: View {
    let day: ReviewDay
    let interval: DateInterval
    let spans: [RhythmSpan]
    let ticks: [(hour: Int, position: Double, label: String)]
    let showScale: Bool
    let boundary: DayBoundary
    let select: (Date, UUID?) -> Void
    @ViewState private var hovered: ReviewFocusSpan.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(day: ReviewDay, interval: DateInterval, spans: [RhythmSpan],
         ticks: [(hour: Int, position: Double, label: String)], showScale: Bool, boundary: DayBoundary,
         initialHover: ReviewFocusSpan.ID?, select: @escaping (Date, UUID?) -> Void) {
        self.day = day
        self.interval = interval
        self.spans = spans
        self.ticks = ticks
        self.showScale = showScale
        self.boundary = boundary
        self.select = select
        _hovered = ViewState(initialValue: spans.contains { $0.id == initialHover } ? initialHover : nil)
    }

    /// 日期列与时长列的宽度。
    private static var dateWidth: CGFloat { AppLanguage.current == .english ? 64 : 54 }
    private static let totalWidth: CGFloat = 64
    /// 悬停描边比片段各边多出的距离与线宽。
    private static let outlineInset: CGFloat = 2
    private static let outlineWidth: CGFloat = 1.5
    /// 气泡与时间带上缘的间距。
    private static let bubbleGap = FocusDesign.Space.tight
    /// 气泡内文字的最大宽度；长事项名截断。
    private static let bubbleTextWidth: CGFloat = 260

    private var zone: TimeZone { boundary.timeZone }
    private var bandY: CGFloat { showScale ? RhythmSpanGeometry.scaleHeight : 0 }
    private var hoveredSpan: RhythmSpan? { hovered.flatMap { id in spans.first { $0.id == id } } }

    var body: some View {
        let geometries = spans.map { RhythmSpanGeometry(start: $0.span.start, end: $0.span.end, in: interval) }
        Button { select(day.date, hoveredSpan?.span.sessionID) } label: {
            HStack(alignment: .bottom, spacing: FocusDesign.Space.control) {
                Text(FocusPresentation.dayLabel(day.date, timeZone: zone, format: "E M/d"))
                    .lineLimit(1).minimumScaleFactor(0.9)
                    .font(.caption).foregroundStyle(.secondary).frame(width: Self.dateWidth, alignment: .leading)
                    .frame(height: RhythmSpanGeometry.bandHeight)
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
                    ForEach(Array(spans.enumerated()), id: \.element.id) { index, span in
                        RoundedRectangle(cornerRadius: 2).fill(span.color)
                            .layoutValue(key: RhythmElement.self, value: .span(geometries[index]))
                    }
                    if spans.isEmpty {
                        Text(day.isFuture ? L10n.text("未到", "Future") : L10n.text("未记录", "No data")).font(.caption2).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity)
                .overlay { hoverLayer(geometries) }
                Text(day.total > 0 ? FocusPresentation.shortDuration(day.total) : "—")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: Self.totalWidth, alignment: .trailing).frame(height: RhythmSpanGeometry.bandHeight)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(day.isFuture)
        // 气泡向上越出本行，盖在上一行之上。
        .zIndex(hovered == nil ? 0 : 1)
        .accessibilityLabel(spokenLabel)
        .accessibilityHint(L10n.text("查看当天记录", "View records for this day"))
        .accessibilityIdentifier("review.rhythm.\(boundary.day(containing: day.date).storageValue)")
        .onChange(of: spans.map(\.id)) { _, _ in hovered = nil }
    }

    private var spokenLabel: String {
        let date = FocusPresentation.dayLabel(day.date, timeZone: zone)
        let duration = TimeMath.formatDuration(day.total)
        return L10n.text("\(date)，\(spans.count) 段，\(duration)",
                         "\(date), \(spans.count) \(spans.count == 1 ? "interval" : "intervals"), \(duration)")
    }

    // MARK: - 悬停

    /// 命中、描边与气泡同在一层；时间带本身不随指针重绘。
    private func hoverLayer(_ geometries: [RhythmSpanGeometry]) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        var id: ReviewFocusSpan.ID?
                        if case .active(let point) = phase,
                           let index = RhythmSpanGeometry.nearest(geometries, to: point.x, in: width) {
                            id = spans[index].id
                        }
                        if hovered != id { hovered = id }
                    }
                if let index = spans.firstIndex(where: { $0.id == hovered }) {
                    let geometry = geometries[index]
                    RoundedRectangle(cornerRadius: 2 + Self.outlineInset)
                        .strokeBorder(Color.primary.opacity(0.6), lineWidth: Self.outlineWidth)
                        .frame(width: geometry.width(in: width) + Self.outlineInset * 2,
                               height: RhythmSpanGeometry.spanHeight + Self.outlineInset * 2)
                        .position(x: geometry.midX(in: width), y: bandY + RhythmSpanGeometry.bandHeight / 2)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    RhythmBubbleLayout(anchor: geometry.midX(in: width), bottom: bandY - Self.bubbleGap) {
                        bubble(spans[index])
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: ReviewHoverBubbleStyle.followDuration), value: hovered)
        }
    }

    private func bubble(_ item: RhythmSpan) -> some View {
        let length = item.span.end.timeIntervalSince(item.span.start)
        return ReviewHoverBubble {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.control) {
                    CategoryLabel(item.categoryName, token: item.colorToken).foregroundStyle(.secondary).fixedSize()
                    Text(item.span.title).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
                }
                Text("\(time(item.span.start)) — \(time(item.span.end)) · \(FocusPresentation.shortDuration(length))")
                    .monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            .font(.caption)
            .frame(maxWidth: Self.bubbleTextWidth, alignment: .leading)
        }
    }

    private func time(_ date: Date) -> String {
        FocusPresentation.dayLabel(date, timeZone: zone, format: "HH:mm")
    }
}

/// 气泡按固有尺寸放置：底边贴在时间带上方，水平居中于片段并向内避让。
private struct RhythmBubbleLayout: Layout {
    let anchor: CGFloat
    let bottom: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let bubble = subviews.first else { return }
        let size = bubble.sizeThatFits(.unspecified)
        let x = RhythmSpanGeometry.bubbleMinX(anchor: anchor, bubbleWidth: size.width, in: bounds.width)
        bubble.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + bottom), anchor: .bottomLeading,
                     proposal: ProposedViewSize(size))
    }
}

// MARK: - 时间带布局

private enum RhythmElement: LayoutValueKey {
    case background
    case tick(Double)
    case label(Double)
    case span(RhythmSpanGeometry)

    static let defaultValue = RhythmElement.background
}

private struct RhythmBandLayout: Layout {
    let showScale: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0,
               height: RhythmSpanGeometry.bandHeight + (showScale ? RhythmSpanGeometry.scaleHeight : 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let bandY: CGFloat = showScale ? RhythmSpanGeometry.scaleHeight : 0
        let bandHeight = RhythmSpanGeometry.bandHeight
        for subview in subviews {
            let frame: CGRect
            switch subview[RhythmElement.self] {
            case .background:
                frame = CGRect(x: 0, y: bandY, width: bounds.width, height: bandHeight)
            case .tick(let position):
                frame = CGRect(x: min(bounds.width - 0.5, bounds.width * position), y: bandY, width: 0.5, height: bandHeight)
            case .label(let position):
                let x = min(max(0, bounds.width * position - 10), max(0, bounds.width - 20))
                frame = CGRect(x: x, y: 0, width: 20, height: RhythmSpanGeometry.scaleHeight)
            case .span(let geometry):
                frame = CGRect(x: geometry.minX(in: bounds.width),
                               y: bandY + (bandHeight - RhythmSpanGeometry.spanHeight) / 2,
                               width: geometry.width(in: bounds.width), height: RhythmSpanGeometry.spanHeight)
            }
            subview.place(at: CGPoint(x: bounds.minX + frame.midX, y: bounds.minY + frame.midY),
                          anchor: .center, proposal: ProposedViewSize(frame.size))
        }
    }
}
