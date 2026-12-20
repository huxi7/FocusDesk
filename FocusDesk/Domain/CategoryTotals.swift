/**
 * [INPUT]: 依赖 DayBoundary 的统计日界、工作区片段与当前时刻。
 * [OUTPUT]: 提供指定统计日以来的分类累计。单次遍历可同时求出全部与近期投入。
 * [POS]: 分类页的只读派生。关闭片段保留到当日末，开放片段截至当前时刻。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum CategoryTotals {
    /// 起点按统计日归一。省略起点时从最早片段所在的统计日起算。
    static func totals(snapshot: WorkspaceSnapshot, from startDay: Date?, now: Date) -> [UUID: TimeInterval] {
        let boundary = DayBoundary(snapshot)
        let result = accumulate(snapshot.sessions, boundary: boundary, now: now, today: boundary.day(containing: now),
                                recentStart: startDay.map { boundary.start(containing: $0) })
        return startDay == nil ? result.all : result.recent
    }

    static func totals(snapshot: WorkspaceSnapshot, recentDays: Int, now: Date)
        -> (all: [UUID: TimeInterval], recent: [UUID: TimeInterval]) {
        let boundary = DayBoundary(snapshot)
        let today = boundary.day(containing: now)
        let first = today.adding(days: 1 - max(0, recentDays))
        return accumulate(snapshot.sessions, boundary: boundary, now: now, today: today, recentStart: boundary.start(of: first))
    }

    private static func accumulate(_ sessions: [SessionRecord], boundary: DayBoundary, now: Date,
                                   today: CalendarDay, recentStart: Date?)
        -> (all: [UUID: TimeInterval], recent: [UUID: TimeInterval]) {
        // 连续统计日的并集只需裁切首尾，跨夏令时仍取真实经过时间。
        let limit = boundary.start(of: today.adding(days: 1))
        var all: [UUID: TimeInterval] = [:]
        var recent: [UUID: TimeInterval] = [:]
        var earliest = limit
        var lastEmpty: [UUID: Date] = [:]
        for session in sessions {
            if session.segments.isEmpty, let id = session.categoryID, session.createdAt < limit {
                lastEmpty[id] = max(lastEmpty[id] ?? session.createdAt, session.createdAt)
            }
            var total: TimeInterval = 0
            var inWindow: TimeInterval = 0
            for segment in session.segments {
                earliest = min(earliest, segment.startedAt)
                let end = min(segment.endedAt ?? now, limit)
                guard end > segment.startedAt else { continue }
                total += end.timeIntervalSince(segment.startedAt)
                if let recentStart, end > recentStart {
                    inWindow += end.timeIntervalSince(max(recentStart, segment.startedAt))
                }
            }
            guard let id = session.categoryID else { continue }
            if total > 0 { all[id, default: 0] += total }
            if inWindow > 0 { recent[id, default: 0] += inWindow }
        }
        // 单日汇总为窗口内的空记录保留零值。最早片段可来自未分类记录。
        if !lastEmpty.isEmpty {
            let first = boundary.start(containing: earliest)
            for (id, date) in lastEmpty {
                if date >= first, all[id] == nil { all[id] = 0 }
                if let recentStart, date >= recentStart, recent[id] == nil { recent[id] = 0 }
            }
        }
        return (all, recent)
    }
}
