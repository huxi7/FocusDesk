/**
 * [INPUT]: 依赖 L10n 的中英文文案、RitualSummary 的事实、TimeMath 的时长格式与 FocusPresentation 的日期格式。
 * [OUTPUT]: 提供仪式面板文案与分类行折叠：日期、时长差、连续、纪录与动作名。
 * [POS]: Ritual 的文案层，RitualPanel 只排版这里给出的字符串。
 *        事实缺席时返回 nil，面板整行不出现；这里不产生差距、评价与口号。
 *        “未分类”指没选分类的记录。它与有分类的记录并列时才列出；当天只有它时，分类构成整段不出现。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

// MARK: - 分类行

/// 面板里的一行分类份额。分类过多时，排在后面的合并为一行“其他”。
struct RitualShareRow: Identifiable, Equatable {
    var id: String
    var name: String
    var colorToken: String?
    var seconds: TimeInterval
    /// 合并行没有自己的分类色，面板用更浅的系统灰与“未分类”区分。
    var isRemainder = false
}

@MainActor
enum RitualWording {
    /// 面板最多列出的分类行数，含合并行。
    static let shareRowLimit = 4
    /// 两天的投入相差不足一分钟时视为相同；面板的时长本身只精确到分。
    static let sameTotalTolerance: TimeInterval = 60

    // MARK: - 日期与动作

    /// 统计日只有年月日；格式化时两端使用同一个时区，结果与用户时区无关。
    static func dateTitle(_ day: CalendarDay) -> String {
        let zone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return FocusPresentation.dayLabel(day.date(in: zone), timeZone: zone, format: "M月d日 EEE")
    }

    /// 补做只发生在次日，被收束的一天就是昨天。
    static func makeupNote(_ summary: RitualSummary) -> String? {
        summary.isMakeup ? L10n.text("昨天", "Yesterday") : nil
    }

    static func actionTitle(_ summary: RitualSummary) -> String {
        summary.isMakeup ? L10n.text("收束昨天", "Wrap up yesterday") : L10n.text("收束今天", "Wrap up today")
    }

    // MARK: - 当天的独特事实

    /// 前一天未记录时不写差值。
    static func delta(_ summary: RitualSummary) -> String? {
        guard let previous = summary.previousTotal else { return nil }
        let difference = summary.total - previous
        if abs(difference) < sameTotalTolerance { return L10n.text("与前一天相同", "Same as the day before") }
        let duration = TimeMath.formatDuration(abs(difference))
        return difference > 0
            ? L10n.text("比前一天多 \(duration)", "\(duration) more than the day before")
            : L10n.text("比前一天少 \(duration)", "\(duration) less than the day before")
    }

    /// 当天未达保底时不提连续，也不提中断。
    static func streak(_ summary: RitualSummary) -> String? {
        summary.streakDays.map { L10n.text("连续第 \($0) 天", "\($0)-day streak") }
    }

    static func record(_ summary: RitualSummary) -> String? {
        switch summary.recordNote {
        case .newRecord: L10n.text("新的单日纪录", "New daily record")
        case .rank(let rank): L10n.text("历史第 \(rank) 长的一天", "Ranked #\(rank) for focus time")
        case nil: nil
        }
    }

    // MARK: - 分类构成

    /// 保留投入最多的几行；超出上限时，其余合并为“其他”，总量不变。
    /// 当天的记录都没选分类时不列构成：唯一的一行“未分类”只是把总时长重写一遍。
    static func shareRows(_ summary: RitualSummary) -> [RitualShareRow] {
        let shares = summary.categories.filter { $0.seconds > 0 }
        guard shares.contains(where: { $0.categoryID != nil }) else { return [] }
        let rows = shares.map { RitualShareRow(id: $0.id, name: $0.categoryID == nil ? L10n.text("未分类", "Uncategorized") : $0.name, colorToken: $0.colorToken, seconds: $0.seconds) }
        guard rows.count > shareRowLimit else { return rows }
        let kept = rows.prefix(shareRowLimit - 1)
        let remainder = rows.dropFirst(shareRowLimit - 1).reduce(0) { $0 + $1.seconds }
        return kept + [RitualShareRow(id: "remainder", name: L10n.text("其他", "Other"), colorToken: nil, seconds: remainder, isRemainder: true)]
    }
}
