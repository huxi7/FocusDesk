/**
 * [INPUT]: 依赖工作区片段、ReviewSummary 日期与固定统计时区。
 * [OUTPUT]: 提供同期对比、片段指标、逐日片段与事项排行。
 * [POS]: 只读派生层；跨日片段只计一次，逐日绘图按日边界拆分。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct ReviewFocusSpan: Identifiable {
    struct ID: Hashable { let segment: UUID; let day: Date }
    let id: ID
    let title: String
    let start: Date
    let end: Date
}

struct ReviewTaskTotal: Identifiable {
    let id: UUID
    let title: String
    let categoryID: UUID?
    let duration: TimeInterval
    let latestDate: Date
}

struct ReviewInsights {
    let segmentCount: Int
    let averageSegment: TimeInterval
    let longestSegment: TimeInterval
    let previousTotal: TimeInterval
    let spans: [ReviewFocusSpan]
    let tasks: [ReviewTaskTotal]

    init(snapshot: WorkspaceSnapshot, summary: ReviewSummary, filter: ReviewFilter, now: Date) {
        let zone = TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current
        let calendar = TimeMath.calendar(timeZone: zone)
        let start = summary.days.first?.date ?? calendar.startOfDay(for: now)
        let end = min(now, calendar.date(byAdding: .day, value: 7, to: start) ?? now)
        let previousStart = calendar.date(byAdding: .day, value: -7, to: start) ?? start
        let previousEnd = calendar.date(byAdding: .day, value: -7, to: end) ?? end
        var lengths: [TimeInterval] = []
        var dailySpans: [ReviewFocusSpan] = []
        var taskTotals: [ReviewTaskTotal] = []
        var previous: TimeInterval = 0
        for session in snapshot.sessions where filter.includes(session.categoryID) {
            var duration: TimeInterval = 0
            var latest: Date?
            for segment in session.segments {
                let recordedEnd = min(segment.endedAt ?? now, now)
                previous += max(0, min(recordedEnd, previousEnd).timeIntervalSince(max(segment.startedAt, previousStart)))
                let clippedStart = max(segment.startedAt, start)
                let clippedEnd = min(recordedEnd, end)
                guard clippedEnd > clippedStart else { continue }
                let length = clippedEnd.timeIntervalSince(clippedStart)
                lengths.append(length)
                duration += length
                for day in summary.days {
                    guard let interval = calendar.dateInterval(of: .day, for: day.date) else { continue }
                    let lower = max(clippedStart, interval.start)
                    let upper = min(clippedEnd, interval.end)
                    guard upper > lower else { continue }
                    dailySpans.append(ReviewFocusSpan(id: .init(segment: segment.id, day: day.date),
                                                     title: session.title, start: lower, end: upper))
                    latest = max(latest ?? day.date, day.date)
                }
            }
            if let latest, duration > 0 {
                taskTotals.append(ReviewTaskTotal(id: session.id, title: session.title, categoryID: session.categoryID,
                                                 duration: duration, latestDate: latest))
            }
        }
        segmentCount = lengths.count
        averageSegment = lengths.isEmpty ? 0 : lengths.reduce(0, +) / Double(lengths.count)
        longestSegment = lengths.max() ?? 0
        previousTotal = previous
        spans = dailySpans.sorted { $0.start < $1.start }
        tasks = taskTotals.sorted { $0.duration == $1.duration ? $0.id.uuidString < $1.id.uuidString : $0.duration > $1.duration }
    }
}
