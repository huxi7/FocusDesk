/**
 * [INPUT]: 依赖工作区片段、ReviewSummary 日期、ReviewFilter 分类范围与 DayBoundary 的统计日区间。
 * [OUTPUT]: 提供同期、片段、聚合事项、峰值小时和任意统计日时间带。
 * [POS]: 只读派生层；关闭片段保留事实，开放片段截至 now。片段按日界拆分，峰值小时仍按真实钟点。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct ReviewFocusSpan: Identifiable {
    struct ID: Hashable { let segment: UUID; let day: Date }
    let id: ID
    let title: String
    let start: Date
    let end: Date
    let sessionID: UUID
    let categoryID: UUID?
}

struct ReviewTaskTotal: Identifiable {
    let id: UUID
    let title: String
    let categoryID: UUID?
    let duration: TimeInterval
    let latestDate: Date
    let sessionIDs: [UUID]
    let latestSessionID: UUID
    let recordCount: Int
    let activeDayCount: Int
}

struct ReviewInsights {
    let segmentCount: Int
    let averageSegment: TimeInterval
    let longestSegment: TimeInterval
    let previousTotal: TimeInterval
    let spans: [ReviewFocusSpan]
    let tasks: [ReviewTaskTotal]
    let peakHour: Int?
    let peakHourDuration: TimeInterval

    init(snapshot: WorkspaceSnapshot, summary: ReviewSummary, filter: ReviewFilter, now: Date) {
        let boundary = DayBoundary(snapshot)
        let calendar = boundary.calendar
        let days = summary.days.map { boundary.interval(containing: $0.date) }
            .sorted { $0.start < $1.start }
        let includes = filter.categoryPredicate(in: snapshot)
        let dailySpans = Self.spans(snapshot: snapshot, days: days, includes: includes, now: now)
        let lengths = Dictionary(grouping: dailySpans, by: \.id.segment).values.map { spans in
            spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        }
        segmentCount = lengths.count
        averageSegment = lengths.isEmpty ? 0 : lengths.reduce(0, +) / Double(lengths.count)
        longestSegment = lengths.max() ?? 0
        spans = dailySpans
        tasks = Self.taskTotals(spans: dailySpans)

        // 关闭片段可晚于回拨后的 now；同期截止随已确认贡献延伸。
        let start = days.first?.start ?? boundary.start(containing: now)
        let end = min(days.last?.end ?? start, max(now, dailySpans.map(\.end).max() ?? start))
        let previousStart = boundary.start(of: boundary.day(containing: start).adding(days: -7))
        // 截止时刻按当地钟点回退七天，与本期对齐到同一时刻。
        let previousEnd = calendar.date(byAdding: .day, value: -7, to: end) ?? end
        previousTotal = snapshot.sessions.filter { includes($0.categoryID) }.reduce(0) { total, session in
            total + session.segments.reduce(0) { subtotal, segment in
                let lower = max(segment.startedAt, previousStart)
                let upper = min(segment.endedAt ?? now, previousEnd)
                return subtotal + max(0, upper.timeIntervalSince(lower))
            }
        }

        let hours = Self.hourTotals(spans: dailySpans, calendar: calendar)
        var peak: Int?
        var duration: TimeInterval = 0
        for hour in hours.indices where hours[hour] > duration {
            peak = hour
            duration = hours[hour]
        }
        peakHour = peak
        peakHourDuration = duration
    }

    static func spans(snapshot: WorkspaceSnapshot, on date: Date, filter: ReviewFilter, now: Date) -> [ReviewFocusSpan] {
        spans(snapshot: snapshot, days: [DayBoundary(snapshot).interval(containing: date)],
              includes: filter.categoryPredicate(in: snapshot), now: now)
    }

    // MARK: - 日期交集

    private static func spans(snapshot: WorkspaceSnapshot, days: [DateInterval], includes: (UUID?) -> Bool,
                              now: Date) -> [ReviewFocusSpan] {
        var result: [ReviewFocusSpan] = []
        for session in snapshot.sessions where includes(session.categoryID) {
            for segment in session.segments {
                let recordedEnd = segment.endedAt ?? now
                for day in days {
                    let start = max(segment.startedAt, day.start)
                    let end = min(recordedEnd, day.end)
                    guard end > start else { continue }
                    result.append(ReviewFocusSpan(id: .init(segment: segment.id, day: day.start),
                                                  title: session.title, start: start, end: end,
                                                  sessionID: session.id, categoryID: session.categoryID))
                }
            }
        }
        return result.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end < $1.end }
            if $0.sessionID != $1.sessionID { return $0.sessionID.uuidString < $1.sessionID.uuidString }
            return $0.id.segment.uuidString < $1.id.segment.uuidString
        }
    }

    // MARK: - 事项聚合

    private struct TaskKey: Hashable {
        let categoryID: UUID?
        let title: String
    }

    private static func taskTotals(spans: [ReviewFocusSpan]) -> [ReviewTaskTotal] {
        let groups = Dictionary(grouping: spans) {
            TaskKey(categoryID: $0.categoryID, title: $0.title.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return groups.compactMap { key, members -> ReviewTaskTotal? in
            let sessionIDs = Set(members.map(\.sessionID)).sorted { $0.uuidString < $1.uuidString }
            let latest = members.max {
                $0.end == $1.end ? $0.sessionID.uuidString > $1.sessionID.uuidString : $0.end < $1.end
            }
            guard let id = sessionIDs.first, let latest else { return nil }
            return ReviewTaskTotal(id: id, title: key.title, categoryID: key.categoryID,
                                   duration: members.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) },
                                   latestDate: latest.id.day, sessionIDs: sessionIDs, latestSessionID: latest.sessionID,
                                   recordCount: sessionIDs.count, activeDayCount: Set(members.map(\.id.day)).count)
        }.sorted { $0.duration == $1.duration ? $0.id.uuidString < $1.id.uuidString : $0.duration > $1.duration }
    }

    // MARK: - 钟面小时

    private static func hourTotals(spans: [ReviewFocusSpan], calendar: Calendar) -> [TimeInterval] {
        var totals = Array(repeating: TimeInterval(0), count: 24)
        for span in spans {
            var cursor = span.start
            while cursor < span.end {
                // 当前偏移决定下一整点；夏令时跳变先截断，再按新偏移继续。
                let offset = TimeInterval(calendar.timeZone.secondsFromGMT(for: cursor))
                let clockSeconds = cursor.timeIntervalSince1970 + offset
                var end = Date(timeIntervalSince1970: (floor(clockSeconds / 3600) + 1) * 3600 - offset)
                if let transition = calendar.timeZone.nextDaylightSavingTimeTransition(after: cursor), transition > cursor {
                    end = min(end, transition)
                }
                end = min(end, span.end)
                totals[calendar.component(.hour, from: cursor)] += end.timeIntervalSince(cursor)
                cursor = end
            }
        }
        return totals
    }
}
