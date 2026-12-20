/**
 * [INPUT]: L10n、依赖值类型记录、日期和 DayBoundary 的统计日区间。
 * [OUTPUT]: 按统计日或已求出的区间计算片段交集。提供当日总量与目标计入量、统计时区公历、统计日分类汇总及统一时长格式。
 * [POS]: 纯计算层；统计日区间只求一次，片段贡献供筛选与分类累计共用。calendar 只做钟点计算。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum TimeMath {
    static func calendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func duration(of session: SessionRecord, at now: Date) -> TimeInterval {
        session.segments.reduce(0) { $0 + max(0, ($1.endedAt ?? now).timeIntervalSince($1.startedAt)) }
    }

    static func contribution(of session: SessionRecord, on date: Date, boundary: DayBoundary, now: Date) -> TimeInterval {
        contribution(of: session, in: boundary.interval(containing: date), now: now)
    }

    static func contribution(of session: SessionRecord, in day: DateInterval, now: Date) -> TimeInterval {
        return session.segments.reduce(0) { result, segment in
            let start = max(segment.startedAt, day.start)
            let end = min(segment.endedAt ?? now, day.end)
            return result + max(0, end.timeIntervalSince(start))
        }
    }

    static func summary(snapshot: WorkspaceSnapshot, on date: Date, now: Date) -> DailySummary {
        let day = DayBoundary(snapshot).interval(containing: date)
        let rows = snapshot.sessions.compactMap { session -> (session: SessionRecord, seconds: TimeInterval, start: Date)? in
            let seconds = contribution(of: session, in: day, now: now)
            guard seconds > 0 || (session.segments.isEmpty && session.createdAt >= day.start && session.createdAt < day.end) else {
                return nil
            }
            return (session, seconds, session.segments.lazy.map(\.startedAt).min() ?? session.createdAt)
        }.sorted { $0.start > $1.start }
        let categoryNames = Dictionary(snapshot.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var totals: [String: CategoryTotal] = [:]
        for row in rows {
            let session = row.session
            let key = session.categoryID?.uuidString ?? "uncategorized"
            let name = session.categoryID.flatMap { categoryNames[$0] } ?? L10n.text("未分类", "Uncategorized")
            var entry = totals[key] ?? CategoryTotal(categoryID: session.categoryID, name: name, duration: 0)
            entry.duration += row.seconds
            totals[key] = entry
        }
        let categories = totals.values.sorted { a, b in
            a.duration == b.duration ? a.name < b.name : a.duration > b.duration
        }
        return DailySummary(total: categories.reduce(0) { $0 + $1.duration }, categories: categories, sessions: rows.map(\.session))
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let value = wholeSeconds(seconds)
        if value < 60 { return L10n.text("\(value)秒", "\(value)s") }
        let hours = value / 3600
        let minutes = value % 3600 / 60
        return hours > 0 ? L10n.text("\(hours)时\(minutes)分", "\(hours)h \(minutes)m") : L10n.text("\(minutes)分", "\(minutes)m")
    }

    static func clockDuration(_ seconds: TimeInterval) -> String {
        let value = wholeSeconds(seconds)
        if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value % 3600 / 60, value % 60) }
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    private static func wholeSeconds(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite else { return 0 }
        return Int(min(max(0, seconds.rounded(.down)), Double(Int32.max)))
    }
}

/// 仅保存统计日内的已确认秒数与开放片段起点。单工作区至多有一个开放片段。
struct DayFocusTotals: Sendable {
    let interval: DateInterval
    private var closedTotal: TimeInterval = 0
    private var closedGoal: TimeInterval = 0
    private var open: (start: Date, included: Bool)?

    init(snapshot: WorkspaceSnapshot, now: Date) {
        interval = DayBoundary(snapshot).interval(containing: now)
        let yardstick = FocusYardstick(snapshot)
        for session in snapshot.sessions {
            let included = yardstick.includes(session.categoryID)
            for segment in session.segments {
                let start = max(segment.startedAt, interval.start)
                if let end = segment.endedAt {
                    let seconds = max(0, min(end, interval.end).timeIntervalSince(start))
                    closedTotal += seconds
                    if included { closedGoal += seconds }
                } else {
                    open = (start, included)
                }
            }
        }
    }

    func totals(at now: Date) -> (today: TimeInterval, goal: TimeInterval) {
        guard let open else { return (closedTotal, closedGoal) }
        let elapsed = max(0, min(now, interval.end).timeIntervalSince(open.start))
        return (closedTotal + elapsed, closedGoal + (open.included ? elapsed : 0))
    }
}
