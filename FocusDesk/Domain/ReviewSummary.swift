/**
 * [INPUT]: 依赖 L10n、TimeMath 的统计日交集和 DayBoundary 的统计日。
 * [OUTPUT]: 提供七日回顾与按统计日、分类范围生成的每日摘要。
 * [POS]: 只读派生层；周期日期取各统计日起点，周从周一的日界开始。空白日不推断学习行为，不存累计缓存。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum ReviewPeriod: String, CaseIterable, Identifiable {
    case recent = "近 7 天", thisWeek = "本周", lastWeek = "上周"

    var title: String {
        switch self {
        case .recent: L10n.text(rawValue, "Last 7 days")
        case .thisWeek: L10n.text(rawValue, "This week")
        case .lastWeek: L10n.text(rawValue, "Last week")
        }
    }
    var id: Self { self }

    /// 返回七个统计日的起点。
    func dates(now: Date, boundary: DayBoundary) -> [Date] {
        let today = boundary.day(containing: now)
        let monday = today.adding(days: -today.daysSinceMonday)
        let first: CalendarDay
        switch self {
        case .recent: first = today.adding(days: -6)
        case .thisWeek: first = monday
        case .lastWeek: first = monday.adding(days: -7)
        }
        return (0..<7).map { boundary.start(of: first.adding(days: $0)) }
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
        let boundary = DayBoundary(snapshot)
        let today = boundary.day(containing: now)
        days = period.dates(now: now, boundary: boundary).map { date in
            let daily = TimeMath.summary(snapshot: snapshot, on: date, now: now)
            let categories = daily.categories.filter { filter.includes($0.categoryID) && $0.duration > 0 }
            return ReviewDay(date: date, total: categories.reduce(0) { $0 + $1.duration },
                             categories: categories, isFuture: boundary.day(containing: date) > today)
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
        let boundary = DayBoundary(snapshot)
        let daily = TimeMath.summary(snapshot: snapshot, on: date, now: now)
        let sessions = daily.sessions.filter {
            filter.includes($0.categoryID)
        }
        let selectedIDs = Set(sessions.map(\.id))
        var filtered = snapshot
        filtered.sessions = snapshot.sessions.filter { selectedIDs.contains($0.id) }
        let categories = TimeMath.summary(snapshot: filtered, on: date, now: now).categories
        var lines = [L10n.text("\(boundary.day(containing: date).storageValue) · 专注回顾", "\(boundary.day(containing: date).storageValue) · Focus summary"), L10n.text("合计：\(TimeMath.formatDuration(categories.reduce(0) { $0 + $1.duration }))", "Total: \(TimeMath.formatDuration(categories.reduce(0) { $0 + $1.duration }))")]
        for category in categories { lines.append(category.name + L10n.text("：", ": ") + TimeMath.formatDuration(category.duration)) }
        for session in sessions {
            let duration = TimeMath.contribution(of: session, on: date, boundary: boundary, now: now)
            lines.append("- \(session.title) · \(TimeMath.formatDuration(duration))")
            if !session.note.isEmpty { lines.append("  \(session.note)") }
        }
        if sessions.isEmpty { lines.append(L10n.text("当前筛选下没有记录。", "No records match this filter.")) }
        return lines.joined(separator: "\n")
    }
}
