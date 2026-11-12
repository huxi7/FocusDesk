/**
 * [INPUT]: 依赖 DayBoundary 的统计日、TimeMath 的单日交集与完整快照。
 * [OUTPUT]: 提供按统计日裁切的分类累计投入。
 * [POS]: 分类页与后续仪式面板共用的派生统计。只读取片段，不存重复累计。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum CategoryTotals {
    /// 每个分类在统计日区间 [startDay, now] 内的累计投入。
    /// startDay 为 nil 时从最早片段所在的统计日起算。未分类不计入结果。
    /// 跨日片段按统计日裁切，与记录页和概览使用同一口径。
    static func totals(snapshot: WorkspaceSnapshot, from startDay: Date?, now: Date) -> [UUID: TimeInterval] {
        let boundary = DayBoundary(snapshot)
        let earliest = startDay ?? snapshot.sessions.flatMap(\.segments).map(\.startedAt).min()
        guard let earliest else { return [:] }
        var day = boundary.day(containing: earliest)
        let last = boundary.day(containing: now)
        var result: [UUID: TimeInterval] = [:]
        while day <= last {
            for total in TimeMath.summary(snapshot: snapshot, on: boundary.start(of: day), now: now).categories {
                guard let id = total.categoryID else { continue }
                result[id, default: 0] += total.duration
            }
            day = day.adding(days: 1)
        }
        return result
    }
}
