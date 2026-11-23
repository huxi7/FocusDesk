/**
 * [INPUT]: 依赖 ReviewSummary 的七日摘要、上一同期总量、可比的每日目标、DayBoundary 的统计日、
 *          HeroDuration 的大号时长与 FocusPresentation 的时长格式。
 * [OUTPUT]: 提供概览本期卡 ReviewPeriodCard 与它的文案和条长规则 ReviewPeriodWording。
 * [POS]: 概览首行的窄卡。自上而下三段：大号累计专注、同期对照、卡底两格事实。
 *        同期对照把“较上一同期百分之几”画成两根共用刻度的横条：差距靠长度读出，百分比退为补充。
 *        卡片与图表等高时，弹性留白均分在同期对照的上下，不留成一整块空白。
 *        时段或筛选变化时，主数字滚动、横条伸缩；减少动态效果时直接换值。
 *        目标可比时，天数一格数达到目标的天数，与柱状图目标线同一口径；否则数有记录的天数。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewPeriodCard: View {
    let summary: ReviewSummary
    let previousTotal: TimeInterval
    /// 筛选范围与每日目标范围相同时的目标时长；否则为 nil。
    let goal: TimeInterval?
    let boundary: DayBoundary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 长时长在窄卡内缩小，保留完整数值。
    private static let minimumScale: CGFloat = 0.7
    /// 数字滚动与横条伸缩共用的时长。
    private static let changeDuration = 0.35

    var body: some View {
        let elapsedDays = summary.days.filter { !$0.isFuture }.count
        let average = summary.total / Double(max(1, elapsedDays))
        let total = FocusPresentation.shortDuration(summary.total)
        let dayFact = ReviewPeriodWording.days(summary.days, goal: goal)
        GroupBox {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                    Text("累计专注").font(FocusDesign.detail).foregroundStyle(.secondary)
                    Text(HeroDuration.styled(total, digitSize: HeroDuration.cardDigitSize))
                        .lineLimit(1).minimumScaleFactor(Self.minimumScale)
                        .contentTransition(.numericText())
                        .accessibilityLabel("累计专注").accessibilityValue(total)
                        .accessibilityIdentifier("review.total")
                }
                Spacer(minLength: FocusDesign.Space.row)
                ReviewPeriodComparison(total: summary.total, previous: previousTotal, previousRange: previousRange)
                Spacer(minLength: FocusDesign.Space.row)
                Divider()
                HStack(alignment: .top, spacing: FocusDesign.Space.row) {
                    ReviewFact(title: "日均", value: FocusPresentation.shortDuration(average), id: "review.average")
                        .help("按已到日期平均，包含未记录的日期。")
                    ReviewFact(title: dayFact.title, value: dayFact.value, id: "review.activeDays")
                        .help(dayFact.help)
                }
                .padding(.top, FocusDesign.Space.row)
            }
            .animation(reduceMotion ? nil : .snappy(duration: Self.changeDuration), value: summary.total)
            .animation(reduceMotion ? nil : .snappy(duration: Self.changeDuration), value: previousTotal)
        } label: { Text("本期").font(FocusDesign.sectionTitle) }
        .accessibilityIdentifier("review.period")
    }

    /// 上一同期的日期范围：本期首末两个统计日各退七天。
    private var previousRange: String? {
        guard let first = summary.days.first, let last = summary.days.last else { return nil }
        func label(_ date: Date) -> String {
            let day = boundary.day(containing: date).adding(days: -7)
            return FocusPresentation.dayLabel(boundary.start(of: day), timeZone: boundary.timeZone, format: "M月d日")
        }
        return "\(label(first.date)) — \(label(last.date))"
    }
}

// MARK: - 同期对照

/// 本期与上一同期各一根横条，共用一个刻度：较长的一根占满，另一根按比例。
private struct ReviewPeriodComparison: View {
    let total: TimeInterval
    let previous: TimeInterval
    let previousRange: String?

    private static let barHeight: CGFloat = 6
    private static let rowSpacing: CGFloat = 6
    /// 上一同期是参照，不是数据：取次要色，弱于本期。
    private static let previousOpacity = 0.45
    private static let trackOpacity = 0.06

    var body: some View {
        let fractions = ReviewPeriodWording.barFractions(total: total, previous: previous)
        let comparison = ReviewPeriodWording.comparison(total: total, previous: previous)
        let previousText = FocusPresentation.shortDuration(previous)
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Grid(alignment: .leading, horizontalSpacing: FocusDesign.Space.control, verticalSpacing: Self.rowSpacing) {
                GridRow {
                    Text("本期").foregroundStyle(.secondary)
                    bar(fractions.current, color: .accentColor)
                    Text(FocusPresentation.shortDuration(total)).gridColumnAlignment(.trailing)
                }
                GridRow {
                    Text("上一同期").foregroundStyle(.secondary)
                    bar(fractions.previous, color: .secondary.opacity(Self.previousOpacity))
                    Text(previousText).foregroundStyle(.secondary)
                }
                .help(previousRange.map { "上一同期：\($0)，截至与本期相同的时刻。" } ?? "")
            }
            .monospacedDigit().lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.tight) {
                if let symbol = comparison.symbol {
                    Image(systemName: symbol).imageScale(.small).fontWeight(.semibold)
                }
                Text(comparison.text).contentTransition(.numericText())
            }
            .foregroundStyle(.secondary)
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(comparison.spoken)。上一同期\(previousText)")
        .accessibilityIdentifier("review.comparison")
    }

    private func bar(_ fraction: Double, color: Color) -> some View {
        Capsule().fill(Color.primary.opacity(Self.trackOpacity))
            .overlay { ReviewBarFill(fraction: fraction).fill(color) }
            .frame(height: Self.barHeight)
    }
}

/// 从左缘起、按比例截取的圆头条。比例可动画。有投入时至少画成一个圆点。
private struct ReviewBarFill: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard fraction > 0 else { return Path() }
        let width = max(rect.height, rect.width * min(1, fraction))
        return Path(roundedRect: CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height),
                    cornerRadius: rect.height / 2)
    }
}

// MARK: - 本期卡文案

/// 只陈述事实。目标按当前每日目标衡量，只数所选时段内的日子。
enum ReviewPeriodWording {
    /// 同期比较。方向由箭头给出，颜色保持中性：增减都是事实，不是评价。
    struct Comparison: Equatable {
        /// 增加或减少时的箭头符号；持平与无可比数据时为 nil。
        var symbol: String?
        var text: String
        /// 读屏不念箭头，方向写进文字。
        var spoken: String
    }

    /// 天数一格：标题、值与悬停说明。
    struct DayFact: Equatable {
        var title: String
        var value: String
        var help: String
    }

    static func comparison(total: TimeInterval, previous: TimeInterval) -> Comparison {
        guard previous > 0 else { return Comparison(symbol: nil, text: "上一同期无记录", spoken: "上一同期无记录") }
        let change = (total - previous) / previous * 100
        if abs(change) < 0.5 { return Comparison(symbol: nil, text: "与上一同期基本持平", spoken: "与上一同期基本持平") }
        let number = abs(change).formatted(.number.precision(.fractionLength(0)))
        return Comparison(symbol: change > 0 ? "arrow.up" : "arrow.down", text: "\(number)% 较上一同期",
                          spoken: "较上一同期\(change > 0 ? "增加" : "减少") \(number)%")
    }

    /// 两根横条共用的刻度：较大的一方为 1，另一方按比例；都为零时都不画。
    static func barFractions(total: TimeInterval, previous: TimeInterval) -> (current: Double, previous: Double) {
        let scale = max(total, previous)
        guard scale > 0 else { return (0, 0) }
        return (max(0, total) / scale, max(0, previous) / scale)
    }

    /// goal 可比时数达到目标的天数，对应柱状图里越过目标线的柱子；否则数有记录的天数。
    /// 分母是已到的天数，未来日不计。
    static func days(_ days: [ReviewDay], goal: TimeInterval?) -> DayFact {
        let elapsed = days.filter { !$0.isFuture }.count
        if let goal, goal > 0 {
            let reached = days.filter { $0.total >= goal }.count
            return DayFact(title: "达标", value: "\(reached) / \(elapsed) 天",
                           help: "已到 \(elapsed) 天，其中 \(reached) 天达到当前每日目标。")
        }
        let active = days.filter { $0.total > 0 }.count
        return DayFact(title: "有记录", value: "\(active) / \(elapsed) 天",
                       help: "已到 \(elapsed) 天，其中 \(active) 天有专注记录。")
    }
}

// MARK: - 底部事实

/// 本期卡底部的一格事实：小标题在上，值在下。两格等宽并列。
private struct ReviewFact: View {
    let title: String
    let value: String
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.body.weight(.medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(.numericText())
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
