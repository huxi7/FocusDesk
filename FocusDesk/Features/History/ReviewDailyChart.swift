/**
 * [INPUT]: 依赖 L10n、AppLanguage、筛选后的七日摘要、可比的每日目标、DayBoundary、系统颜色与当天记录入口。
 * [OUTPUT]: 提供每日投入柱状图 DailyReviewChart，七个固定槽位对应七个统计日；提供共用悬停气泡 ReviewHoverBubble。
 * [POS]: 概览的视觉重心。Canvas 一次绘制网格、目标线与柱子；原生 Text 保留日期、坐标与未记录文案。
 *        目标线只在筛选范围与每日目标范围相同时出现，纵轴始终容纳目标。
 *        目标线的标签写目标数值，与纵轴刻度同列同格式，取强调色；整页只有这里写出目标是多少。
 *        日期与刻度在布局前生成，Layout 缓存文字尺寸；缩放只移动既有标签。
 *        单一命中层独占悬停状态：整列高亮带加柱顶时长气泡，悬停不重绘柱子。
 *        逐日读屏按钮保留日期标识。气泡外观 ReviewHoverBubble 与专注节奏共用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct DailyReviewChart: View {
    let days: [ReviewDay]
    /// 筛选范围与每日目标范围相同时的目标时长。nil 表示柱子与目标口径不同，不画目标线。
    var goal: TimeInterval?
    let boundary: DayBoundary
    let now: Date
    /// 仅供离屏渲染验收：以指定柱位的悬停态出现。
    var initialHover: Int?
    let select: (Date) -> Void

    /// 沿用原柱宽、纵轴余量与最小半小时刻度。
    nonisolated static let barWidth: CGFloat = 22
    nonisolated private static let minimumHours = 0.5
    nonisolated private static let scaleHeadroom = 1.12
    private static let axisLineWidth: CGFloat = 0.5
    private static let axisLineOpacity = 0.28
    /// 目标线是参照，不是数据：细虚线，弱于柱子。
    private static let goalLineWidth: CGFloat = 1
    private static let goalLineDash: [CGFloat] = [4, 3]
    private static let goalLineOpacity = 0.6

    struct DayLabels {
        let key: String
        let isToday: Bool
        let weekday: String
        let date: String
        let fullDate: String
        let duration: String
    }

    struct Scale: Equatable {
        let tick: Double
        let ceiling: Double
        /// 目标的小时数。纵轴上限始终不低于它，目标线不会画出图外。
        let goal: Double?
        var maximum: Double { ceiling * DailyReviewChart.scaleHeadroom }
        var ticks: [Double] { Array(stride(from: 0, through: ceiling, by: tick)) }
        /// 目标数值标签占用纵轴位置；距它不足 0.4 个刻度的刻度文字让位，网格线保留。
        var labeledTicks: [Double] {
            guard let goal else { return ticks }
            return ticks.filter { abs($0 - goal) >= tick * 0.4 }
        }

        init(totals: [TimeInterval], goal: TimeInterval? = nil) {
            let goalHours = goal.flatMap { $0 > 0 ? $0 / 3_600 : nil }
            let largest = max(DailyReviewChart.minimumHours, (totals.max() ?? 0) / 3_600, goalHours ?? 0)
            tick = largest > 8 ? ceil(largest / 4) : largest > 4 ? 2 : largest > 2 ? 1 : 0.5
            ceiling = ceil(largest / tick) * tick
            self.goal = goalHours
        }
    }

    var body: some View {
        let scale = Scale(totals: days.map(\.total), goal: goal)
        let today = boundary.day(containing: now)
        let labels = days.map { day in
            let date = boundary.day(containing: day.date)
            return DayLabels(key: date.storageValue, isToday: date == today,
                             weekday: date == today ? L10n.text("今天", "Today") : FocusPresentation.dayLabel(day.date, timeZone: boundary.timeZone, format: "EEE"),
                             date: FocusPresentation.dayLabel(day.date, timeZone: boundary.timeZone, format: "M/d"),
                             fullDate: FocusPresentation.dayLabel(day.date, timeZone: boundary.timeZone),
                             duration: day.total > 0 ? FocusPresentation.shortDuration(day.total) : day.isFuture ? L10n.text("未到", "Future") : L10n.text("未记录", "No data"))
        }
        ReviewDailyChartLayout(count: days.count, scale: scale) {
            Canvas { context, size in
                let geometry = Geometry(size: size, count: days.count)
                var grid = Path()
                for tick in scale.ticks {
                    let y = geometry.y(hours: tick, maximum: scale.maximum)
                    grid.move(to: CGPoint(x: geometry.plot.minX, y: y))
                    grid.addLine(to: CGPoint(x: geometry.plot.maxX, y: y))
                }
                context.stroke(grid, with: .color(.secondary.opacity(Self.axisLineOpacity)), lineWidth: Self.axisLineWidth)
                // 目标线先画，达到目标的柱子越过它。
                if let goal = scale.goal {
                    let y = geometry.y(hours: goal, maximum: scale.maximum)
                    var line = Path()
                    line.move(to: CGPoint(x: geometry.plot.minX, y: y))
                    line.addLine(to: CGPoint(x: geometry.plot.maxX, y: y))
                    context.stroke(line, with: .color(.accentColor.opacity(Self.goalLineOpacity)),
                                   style: StrokeStyle(lineWidth: Self.goalLineWidth, dash: Self.goalLineDash))
                }
                var bars = Path()
                for (index, day) in days.enumerated() where day.total > 0 {
                    let frame = geometry.bar(index: index, hours: day.total / 3_600, maximum: scale.maximum)
                    bars.addRoundedRect(in: frame, cornerSize: CGSize(width: FocusDesign.Space.tight, height: FocusDesign.Space.tight))
                }
                context.fill(bars, with: .color(.accentColor))
            }
            .overlay {
                ReviewDailyChartInteraction(days: days, scale: scale, initialHover: initialHover, select: select)
            }
            .accessibilityHidden(true)

            ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                VStack(spacing: FocusDesign.Space.tight) {
                    Text(label.weekday).fontWeight(label.isToday ? .semibold : .regular)
                    Text(label.date).font(.caption2)
                }
                .font(.caption).foregroundStyle(.secondary.opacity(days[index].isFuture ? 0.6 : 1))
                .fixedSize().layoutValue(key: ReviewDailyChartElement.self, value: .day(index))
                .accessibilityHidden(true)
            }
            ForEach(scale.labeledTicks, id: \.self) { hours in
                Text(Self.axisLabel(hours)).font(.caption2).foregroundStyle(.secondary).fixedSize()
                    .layoutValue(key: ReviewDailyChartElement.self, value: .axis(hours))
                    .accessibilityHidden(true)
            }
            if let hours = scale.goal, let goal {
                Text(Self.axisLabel(hours)).font(.caption2.weight(.medium)).foregroundStyle(Color.accentColor).fixedSize()
                    .help(L10n.text("每日目标 \(FocusPresentation.shortDuration(goal))", "Daily goal \(FocusPresentation.shortDuration(goal))"))
                    .layoutValue(key: ReviewDailyChartElement.self, value: .axis(hours))
                    .accessibilityHidden(true)
            }
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                if day.total == 0 {
                    Text(labels[index].duration).font(.caption2).foregroundStyle(.secondary).fixedSize()
                        .layoutValue(key: ReviewDailyChartElement.self, value: .empty(index))
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityChildren {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                Button { select(day.date) } label: { Text(Self.spokenLabel(labels[index], total: day.total, goal: goal)) }
                    .disabled(day.isFuture).accessibilityHint(L10n.text("查看当天记录", "View records for this day"))
                    .accessibilityIdentifier("review.day.\(labels[index].key)")
            }
        }
        .accessibilityIdentifier("review.dailyChart")
    }

    static func axisLabel(_ hours: Double) -> String {
        if hours == 0 { return "0" }
        if hours < 1 { return L10n.text("\(Int(hours * 60))分", "\(Int(hours * 60))m") }
        let value = hours.formatted(.number.precision(.fractionLength(0...1)).locale(AppLanguage.current.locale))
        return L10n.text("\(value)时", "\(value)h")
    }

    /// 读屏看不到目标线，达到目标的日子在文案里说明。
    static func spokenLabel(_ label: DayLabels, total: TimeInterval, goal: TimeInterval?) -> String {
        let reached = goal.map { $0 > 0 && total >= $0 } ?? false
        return L10n.text("\(label.fullDate)，\(label.duration)" + (reached ? "，达到目标" : ""),
                         "\(label.fullDate), \(label.duration)" + (reached ? ", goal met" : ""))
    }

    // MARK: - 绘制、文字与命中共用几何

    struct Geometry {
        static let axisWidth: CGFloat = 32
        static let dateHeight: CGFloat = 36
        /// 气泡与柱顶的间距，也是气泡各边可越出图表的最大距离；后者小于卡片内边距。
        static let bubbleGap = FocusDesign.Space.control
        let size: CGSize
        let plot: CGRect
        let count: Int

        init(size: CGSize, count: Int) {
            self.size = size
            self.count = max(1, count)
            plot = CGRect(x: 0, y: FocusDesign.Space.control,
                          width: max(0, size.width - Self.axisWidth),
                          height: max(0, size.height - Self.dateHeight - FocusDesign.Space.control))
        }

        func center(_ index: Int) -> CGFloat { plot.minX + plot.width * (CGFloat(index) + 0.5) / CGFloat(count) }
        func y(hours: Double, maximum: Double) -> CGFloat { plot.maxY - plot.height * min(1, max(0, hours / maximum)) }

        func bar(index: Int, hours: Double, maximum: Double) -> CGRect {
            let top = y(hours: hours, maximum: maximum)
            let width = min(DailyReviewChart.barWidth, plot.width / CGFloat(count))
            return CGRect(x: center(index) - width / 2, y: top, width: width, height: plot.maxY - top)
        }

        func index(at point: CGPoint) -> Int? {
            guard plot.width > 0, point.x.isFinite, point.y.isFinite, plot.contains(point) else { return nil }
            return min(count - 1, Int((point.x - plot.minX) / plot.width * CGFloat(count)))
        }

        /// 悬停高亮带：整列从图表顶到日期标签底，把柱子与它的日期连成一体。
        func column(_ index: Int) -> CGRect {
            let width = plot.width / CGFloat(count)
            return CGRect(x: plot.minX + width * CGFloat(index), y: 0, width: width, height: size.height)
                .insetBy(dx: FocusDesign.Space.tight / 2, dy: 0)
        }

        /// 气泡水平居中于柱子，悬在柱顶上方，不遮挡这根柱子。
        /// 首尾两列放不下时向内平移；各边越出图表不超过 bubbleGap，仍在卡片之内。
        func bubbleFrame(above bar: CGRect, size bubble: CGSize) -> CGRect {
            let x = max(-Self.bubbleGap, min(bar.midX - bubble.width / 2, size.width + Self.bubbleGap - bubble.width))
            let y = max(-Self.bubbleGap, bar.minY - Self.bubbleGap - bubble.height)
            return CGRect(origin: CGPoint(x: x, y: y), size: bubble)
        }
    }
}

// MARK: - 悬停

private struct ReviewDailyChartInteraction: View {
    let days: [ReviewDay]
    let scale: DailyReviewChart.Scale
    let select: (Date) -> Void
    @ViewState private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 高亮带只提示所在列，不与柱子争夺注意。
    private static let bandOpacity = 0.06

    init(days: [ReviewDay], scale: DailyReviewChart.Scale, initialHover: Int?, select: @escaping (Date) -> Void) {
        self.days = days
        self.scale = scale
        self.select = select
        _hovered = ViewState(initialValue: initialHover)
    }

    var body: some View {
        GeometryReader { proxy in
            let geometry = DailyReviewChart.Geometry(size: proxy.size, count: days.count)
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        let index: Int?
                        if case .active(let point) = phase { index = geometry.index(at: point) }
                        else { index = nil }
                        if hovered != index { hovered = index }
                    }
                    .onTapGesture { point in
                        if let index = geometry.index(at: point), days.indices.contains(index), !days[index].isFuture {
                            select(days[index].date)
                        }
                    }
                // 未来日不可进入，不给悬停反馈。
                if let hovered, days.indices.contains(hovered), !days[hovered].isFuture {
                    let column = geometry.column(hovered)
                    RoundedRectangle(cornerRadius: FocusDesign.Space.control)
                        .fill(Color.primary.opacity(Self.bandOpacity))
                        .frame(width: column.width, height: column.height)
                        .position(x: column.midX, y: column.midY)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    if days[hovered].total > 0 {
                        let bar = geometry.bar(index: hovered, hours: days[hovered].total / 3_600, maximum: scale.maximum)
                        ReviewDailyChartBubbleLayout(geometry: geometry, bar: bar) {
                            ReviewDailyChartBubble(duration: FocusPresentation.shortDuration(days[hovered].total))
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: ReviewHoverBubbleStyle.followDuration), value: hovered)
        }
        .onChange(of: days.map(\.date)) { _, _ in hovered = nil }
    }
}

/// 柱顶的时长气泡。日期由高亮带下方的日期标签给出，气泡只写时长。
struct ReviewDailyChartBubble: View {
    let duration: String

    var body: some View {
        ReviewHoverBubble {
            Text(duration)
                .font(FocusDesign.detail.weight(.semibold)).monospacedDigit().lineLimit(1)
                .contentTransition(.numericText())
        }
    }
}

/// 概览图表共用的悬停气泡外观：窗口底色、系统细线与一层软影。柱状图与专注节奏各自提供内容。
struct ReviewHoverBubble<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, ReviewHoverBubbleStyle.horizontalPadding)
            .padding(.vertical, ReviewHoverBubbleStyle.verticalPadding)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: FocusDesign.Space.control))
            .overlay {
                RoundedRectangle(cornerRadius: FocusDesign.Space.control)
                    .strokeBorder(.separator, lineWidth: ReviewHoverBubbleStyle.borderWidth)
            }
            .shadow(color: Color.black.opacity(ReviewHoverBubbleStyle.shadowOpacity),
                    radius: FocusDesign.Space.control, y: FocusDesign.Space.tight)
            .fixedSize()
    }
}

enum ReviewHoverBubbleStyle {
    /// 气泡边框沿用系统细线的一个点宽度。
    static let borderWidth: CGFloat = 1
    /// 阴影只把气泡从卡片上托起。固定取黑色：深色外观下正文色的阴影会变成一圈亮晕。
    static let shadowOpacity = 0.16
    /// 上下内边距小于左右，气泡保持扁平，不压到柱顶。
    static let verticalPadding: CGFloat = 5
    static let horizontalPadding: CGFloat = 10
    /// 气泡跟随指针换位的时长；短于一次眼动。
    static let followDuration = 0.16
}

/// 按气泡固有尺寸放置；位置规则留在 Geometry，可脱离视图测试。
private struct ReviewDailyChartBubbleLayout: Layout {
    let geometry: DailyReviewChart.Geometry
    let bar: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let bubble = subviews.first else { return }
        let frame = geometry.bubbleFrame(above: bar, size: bubble.sizeThatFits(.unspecified))
        bubble.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                     anchor: .topLeading, proposal: ProposedViewSize(frame.size))
    }
}

// MARK: - 标签布局

private enum ReviewDailyChartElement: LayoutValueKey {
    case canvas, day(Int), axis(Double), empty(Int)
    static let defaultValue = Self.canvas
}

private struct ReviewDailyChartLayout: Layout {
    let count: Int
    let scale: DailyReviewChart.Scale

    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { view in
            if case .canvas = view[ReviewDailyChartElement.self] { return .zero }
            return view.sizeThatFits(.unspecified)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        CGSize(width: proposal.width ?? ReviewPeriodMetrics.chartMinimumWidth,
               height: proposal.height ?? ReviewPeriodMetrics.chartHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        let geometry = DailyReviewChart.Geometry(size: bounds.size, count: count)
        for (index, view) in subviews.enumerated() {
            let point: CGPoint
            let anchor: UnitPoint
            switch view[ReviewDailyChartElement.self] {
            case .canvas:
                view.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
                continue
            case .day(let day):
                point = CGPoint(x: geometry.center(day), y: geometry.plot.maxY + FocusDesign.Space.tight)
                anchor = .top
            case .axis(let hours):
                point = CGPoint(x: geometry.plot.maxX + FocusDesign.Space.tight, y: geometry.y(hours: hours, maximum: scale.maximum))
                anchor = .leading
            case .empty(let day):
                point = CGPoint(x: geometry.center(day), y: geometry.plot.maxY - FocusDesign.Space.control)
                anchor = .bottom
            }
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                       anchor: anchor, proposal: ProposedViewSize(cache[index]))
        }
    }
}
