/**
 * [INPUT]: 依赖值类型记录、日期和显式统计时区。
 * [OUTPUT]: 提供片段交集、日分类汇总及统一时长格式。
 * [POS]: 纯计算层；面板与历史共用同一统计规则。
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

    static func contribution(of session: SessionRecord, on date: Date, timeZone: TimeZone, now: Date) -> TimeInterval {
        guard let day = calendar(timeZone: timeZone).dateInterval(of: .day, for: date) else { return 0 }
        return session.segments.reduce(0) { result, segment in
            let start = max(segment.startedAt, day.start)
            let end = min(segment.endedAt ?? now, day.end)
            return result + max(0, end.timeIntervalSince(start))
        }
    }

    static func summary(snapshot: WorkspaceSnapshot, on date: Date, now: Date) -> DailySummary {
        let zone = TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current
        let calendar = calendar(timeZone: zone)
        let rows = snapshot.sessions.filter {
            contribution(of: $0, on: date, timeZone: zone, now: now) > 0
                || ($0.segments.isEmpty && calendar.isDate($0.createdAt, inSameDayAs: date))
        }.sorted {
            ($0.segments.map(\.startedAt).min() ?? $0.createdAt) > ($1.segments.map(\.startedAt).min() ?? $1.createdAt)
        }
        var totals: [String: CategoryTotal] = [:]
        for session in rows {
            let key = session.categoryID?.uuidString ?? "uncategorized"
            let seconds = contribution(of: session, on: date, timeZone: zone, now: now)
            let name = snapshot.categories.first { $0.id == session.categoryID }?.name ?? "未分类"
            var entry = totals[key] ?? CategoryTotal(categoryID: session.categoryID, name: name, duration: 0)
            entry.duration += seconds
            totals[key] = entry
        }
        let categories = totals.values.sorted { a, b in
            a.duration == b.duration ? a.name < b.name : a.duration > b.duration
        }
        return DailySummary(total: categories.reduce(0) { $0 + $1.duration }, categories: categories, sessions: rows)
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let value = wholeSeconds(seconds)
        if value < 60 { return "\(value)秒" }
        let hours = value / 3600
        let minutes = value % 3600 / 60
        return hours > 0 ? "\(hours)时\(minutes)分" : "\(minutes)分"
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
