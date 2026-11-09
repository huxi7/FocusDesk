/**
 * [INPUT]: 依赖 CalendarDay 的公历日期与 ISO 周历。
 * [OUTPUT]: 提供 BackupRetention.keptDays：按日、周、月分级保留每日备份。
 * [POS]: Persistence 的纯计算；BackupService 只在新建当日文件后调用它决定删除哪些旧日期。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

/// restic 语义：每条规则取最近 N 个“有备份的”桶，每桶保留最新一份，三者取并集。
/// 空缺的周和月不占名额，长期不用时旧备份不会被清空。最多保留 7 + 4 + 12 = 23 份。
enum BackupRetention: CaseIterable {
    case daily, weekly, monthly

    var count: Int {
        switch self {
        case .daily: 7
        case .weekly: 4
        case .monthly: 12
        }
    }

    static func keptDays(_ days: some Collection<CalendarDay>) -> Set<CalendarDay> {
        let newestFirst = Set(days).sorted(by: >)
        var kept = Set<CalendarDay>()
        for rule in allCases {
            var buckets = Set<Int>()
            for day in newestFirst {
                let bucket = rule.bucket(day)
                // 新到旧遍历：每个桶首次出现的日期就是该桶最新的一份。
                guard !buckets.contains(bucket) else { continue }
                guard buckets.count < rule.count else { break }
                buckets.insert(bucket)
                kept.insert(day)
            }
        }
        return kept
    }

    private func bucket(_ day: CalendarDay) -> Int {
        switch self {
        case .daily: return day.year * 10_000 + day.month * 100 + day.day
        case .monthly: return day.year * 100 + day.month
        case .weekly:
            // ISO 周从周一开始；跨年周归属 yearForWeekOfYear，不按自然年拆开。
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: day.date(in: calendar.timeZone))
            return (parts.yearForWeekOfYear ?? day.year) * 100 + (parts.weekOfYear ?? 0)
        }
    }
}
