/**
 * [INPUT]: 依赖 TimeMath 的日交集和工作区固定时区。
 * [OUTPUT]: 提供七日回顾与按日期、分类范围生成的每日摘要。
 * [POS]: 只读派生层；空白日不推断学习行为，不存累计缓存。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum ReviewPeriod: String, CaseIterable, Identifiable {
    case recent = "近 7 天", thisWeek = "本周", lastWeek = "上周"
    var id: Self { self }

    func dates(now: Date, timeZone: TimeZone) -> [Date] {
        var calendar = TimeMath.calendar(timeZone: timeZone)
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        let today = calendar.startOfDay(for: now)
        let monday = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let first: Date
        switch self {
        case .recent: first = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        case .thisWeek: first = monday
        case .lastWeek: first = calendar.date(byAdding: .day, value: -7, to: monday) ?? monday
        }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }
}

enum ReviewFilter: Hashable {
    case all, uncategorized, category(UUID)

    func includes(_ categoryID: UUID?) -> Bool {
        switch self {
        case .all: true
        case .uncategorized: categoryID == nil
        case .category(let id): categoryID == id
        }
    }
}

struct ReviewDay: Identifiable {
    let date: Date
    let total: TimeInterval
    let categories: [CategoryTotal]
    let isFuture: Bool
    var id: Date { date }
}

struct ReviewSummary {
    let days: [ReviewDay]
    let categories: [CategoryTotal]
    var total: TimeInterval { days.reduce(0) { $0 + $1.total } }

    init(snapshot: WorkspaceSnapshot, period: ReviewPeriod, filter: ReviewFilter, now: Date) {
        let zone = TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current
        let calendar = TimeMath.calendar(timeZone: zone)
        days = period.dates(now: now, timeZone: zone).map { date in
            let daily = TimeMath.summary(snapshot: snapshot, on: date, now: now)
            let categories = daily.categories.filter { filter.includes($0.categoryID) && $0.duration > 0 }
            return ReviewDay(date: date, total: categories.reduce(0) { $0 + $1.duration },
                             categories: categories, isFuture: date > calendar.startOfDay(for: now))
        }
        var totals: [String: CategoryTotal] = [:]
        for item in days.flatMap(\.categories) {
            var value = totals[item.id] ?? CategoryTotal(categoryID: item.categoryID, name: item.name, duration: 0)
            value.duration += item.duration
            totals[item.id] = value
        }
        categories = totals.values.sorted { $0.duration == $1.duration ? $0.name < $1.name : $0.duration > $1.duration }
    }

    static func dayText(snapshot: WorkspaceSnapshot, date: Date, now: Date, filter: ReviewFilter = .all) -> String {
        let zone = TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current
        let daily = TimeMath.summary(snapshot: snapshot, on: date, now: now)
        let sessions = daily.sessions.filter {
            filter.includes($0.categoryID)
        }
        let selectedIDs = Set(sessions.map(\.id))
        var filtered = snapshot
        filtered.sessions = snapshot.sessions.filter { selectedIDs.contains($0.id) }
        let categories = TimeMath.summary(snapshot: filtered, on: date, now: now).categories
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var lines = ["\(formatter.string(from: date)) · 专注回顾", "合计：\(TimeMath.formatDuration(categories.reduce(0) { $0 + $1.duration }))"]
        for category in categories { lines.append("\(category.name)：\(TimeMath.formatDuration(category.duration))") }
        for session in sessions {
            let duration = TimeMath.contribution(of: session, on: date, timeZone: zone, now: now)
            lines.append("- \(session.title) · \(TimeMath.formatDuration(duration))")
            if !session.note.isEmpty { lines.append("  \(session.note)") }
        }
        if sessions.isEmpty { lines.append("当前筛选下没有记录。") }
        return lines.joined(separator: "\n")
    }
}
