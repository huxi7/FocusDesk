/**
 * [INPUT]: 依赖 WorkspaceSnapshot 的当日配速账本、片段、目标分类、收工钟点与 DayBoundary 的统计日交集。
 * [OUTPUT]: 提供配速分界 PaceThresholds 与 ReminderPace.automaticThresholds。
 * [POS]: 设置与提醒共用的配速入口。同日同口径沿用账本分界；缺少匹配账本时计算历史分界。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

/// 配速分界，取值 0…1。需要的专注占比达到 attention 显示橙色，超过 critical 显示红色。
struct PaceThresholds: Equatable, Sendable {
    var attention: Double
    var critical: Double
    /// 合格日不足七天或两线重合，使用 40% 与 60%。
    var isFallback: Bool

    static let fallback = PaceThresholds(attention: 0.4, critical: 0.6, isFallback: true)
}

enum ReminderPace {
    /// 当日同口径优先取账本分界。否则取当前统计日前目标分类的最近 14 个记录日。
    /// 先选记录日，再过滤窗口；不从更早日期补足合格样本。
    static func automaticThresholds(snapshot: WorkspaceSnapshot, now: Date) -> PaceThresholds {
        guard now.timeIntervalSinceReferenceDate.isFinite,
              (0..<1440).contains(snapshot.endOfDayMinutes),
              snapshot.endOfDayMinutes != snapshot.dayStartHour * 60 else { return .fallback }
        let boundary = DayBoundary(snapshot)
        let day = boundary.day(containing: now)
        if let saved = snapshot.reminderLedger.first(where: { $0.day == day })?.automaticPace,
           saved.timeZoneIdentifier == snapshot.timeZoneIdentifier,
           saved.dayStartHour == snapshot.dayStartHour,
           saved.endOfDayMinutes == snapshot.endOfDayMinutes,
           saved.categoryIDs == snapshot.dailyGoal?.categoryIDs {
            return PaceThresholds(attention: saved.attention, critical: saved.critical, isFallback: saved.isFallback)
        }
        let today = boundary.start(of: day)
        let spans = snapshot.sessions.flatMap { session in
            session.segments.compactMap { segment -> Span? in
                let end = segment.endedAt ?? now
                guard segment.startedAt.timeIntervalSinceReferenceDate.isFinite,
                      end.timeIntervalSinceReferenceDate.isFinite, end > segment.startedAt else { return nil }
                return Span(start: segment.startedAt, end: end, categoryID: session.categoryID)
            }
        }
        var recordedDays = Set<CalendarDay>()
        let categories = snapshot.dailyGoal?.categoryIDs
        let scoped = spans.filter { span in
            categories.map { span.categoryID.map($0.contains) ?? false } ?? true
        }
        for span in scoped where span.start < today {
            let exclusiveEnd = min(span.end, today).timeIntervalSinceReferenceDate.nextDown
            var day = boundary.day(containing: Date(timeIntervalSinceReferenceDate: exclusiveEnd))
            // 任一片段最多贡献最近 14 日，足以求全局最近 14 日。
            for _ in 0..<14 {
                guard boundary.interval(of: day).end > span.start else { break }
                recordedDays.insert(day)
                day = day.adding(days: -1)
            }
        }
        let ratios = recordedDays.sorted(by: >).prefix(14).compactMap { day -> Double? in
            let interval = boundary.interval(of: day)
            let cutoff = boundary.endOfDay(day, minutes: snapshot.endOfDayMinutes)
            let members = spans.filter { $0.start < interval.end && $0.end > interval.start }
            guard let first = members.map({ max($0.start, interval.start) }).min() else { return nil }
            let window = cutoff.timeIntervalSince(first)
            guard window.isFinite, window >= 6 * 3600 else { return nil }
            let contribution = members.reduce(0.0) { sum, span in
                if let categories = snapshot.dailyGoal?.categoryIDs {
                    guard let category = span.categoryID, categories.contains(category) else { return sum }
                }
                return sum + max(0, min(span.end, cutoff).timeIntervalSince(max(span.start, first)))
            }
            guard contribution.isFinite, contribution >= 30 * 60 else { return nil }
            return min(1, max(0, contribution / window))
        }.sorted()
        guard ratios.count >= 7, let maximum = ratios.last else { return .fallback }
        let middle = ratios.count / 2
        let median = ratios.count.isMultiple(of: 2) ? (ratios[middle - 1] + ratios[middle]) / 2 : ratios[middle]
        // 两线重合时没有分级区间，采用默认分界并保持账本有效。
        guard median < maximum else { return .fallback }
        return PaceThresholds(attention: median, critical: maximum, isFallback: false)
    }

    private struct Span {
        let start: Date
        let end: Date
        let categoryID: UUID?
    }
}
