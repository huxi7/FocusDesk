/**
 * [INPUT]: 依赖 L10n、TimeMath 的统计日交集、DayBoundary 的统计日与 FocusYardstick 的目标范围。
 * [OUTPUT]: 提供回顾筛选、七日回顾与每日摘要。目标筛选按当前快照解析。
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
    case all, dailyGoal, uncategorized, category(UUID)

    /// 导航只持有选择。目标不再限定范围或分类消失时回到全部分类。
    func validated(in snapshot: WorkspaceSnapshot) -> Self {
        switch self {
        case .dailyGoal where FocusYardstick(snapshot).activeCategoryIDs == nil: .all
        case .category(let id) where !snapshot.categories.contains(where: { $0.id == id }): .all
        default: self
        }
    }

    /// 单次统计只解析一次目标，所有记录使用同一组分类。
    func categoryPredicate(in snapshot: WorkspaceSnapshot) -> (UUID?) -> Bool {
        switch self {
        case .all: return { _ in true }
        case .dailyGoal:
            let yardstick = FocusYardstick(snapshot)
            guard yardstick.isGoalEnabled else { return { _ in true } }
            return yardstick.includes
        case .uncategorized: return { $0 == nil }
        case .category(let id): return { $0 == id }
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
        let includes = filter.categoryPredicate(in: snapshot)
        days = period.dates(now: now, boundary: boundary).map { date in
            let daily = TimeMath.summary(snapshot: snapshot, on: date, now: now)
            let categories = daily.categories.filter { includes($0.categoryID) && $0.duration > 0 }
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
        let includes = filter.categoryPredicate(in: snapshot)
        let sessions = daily.sessions.filter { includes($0.categoryID) }
        let categories = daily.categories.filter { includes($0.categoryID) }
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
