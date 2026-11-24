/**
 * [INPUT]: 依赖 PresenceEvent 的实际切换时刻与调用方注入的求值时间。
 * [OUTPUT]: 提供已观察在场区间、连续在场判断、回归事实与到达候选。
 * [POS]: 提醒引擎的纯值时间账本。回溯离开会扣除误计区间；长间隔不推断在场。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct ReminderPresence: Sendable {
    /// 每秒驱动允许短暂调度延迟；超过两分钟的未知区间不累计。
    static let maximumObservationGap: TimeInterval = 120
    static let arrivalAbsence: TimeInterval = 3 * 3600

    private(set) var state: PresenceState
    private var cursor: Date
    private var transition: Date
    private var awaySince: Date?
    private var intervals: [DateInterval] = []
    var arrivals: [Date] = []
    var returns: [Date] = []

    init(now: Date, current: PresenceEvent) {
        state = current.state
        cursor = now
        let began = current.date.timeIntervalSinceReferenceDate.isFinite ? min(current.date, now) : now
        transition = began
        awaySince = current.state == .away ? began : nil
    }

    mutating func receive(_ event: PresenceEvent) {
        guard event.date.timeIntervalSinceReferenceDate.isFinite,
              event.date >= transition, event.state != state else { return }
        if event.state == .away {
            if event.date >= cursor { advance(to: event.date) }
            // 空闲检测晚于最后输入，删除已记入的尾部在场时间。
            intervals = intervals.compactMap { interval in
                let end = min(interval.end, event.date)
                return end > interval.start ? DateInterval(start: interval.start, end: end) : nil
            }
            awaySince = event.date
        } else {
            if let awaySince, event.date.timeIntervalSince(awaySince) >= Self.arrivalAbsence {
                arrivals.append(event.date)
            }
            returns.append(event.date)
            awaySince = nil
        }
        state = event.state
        transition = event.date
        cursor = max(cursor, event.date)
    }

    mutating func advance(to now: Date) {
        let elapsed = now.timeIntervalSince(cursor)
        defer { cursor = now }
        if elapsed < 0 {
            // 墙钟回拨后不把同一秒记两次，也不制造新的到达。
            intervals = intervals.compactMap { interval in
                let end = min(interval.end, now)
                return end > interval.start ? DateInterval(start: interval.start, end: end) : nil
            }
            transition = min(transition, now)
            if let awaySince { self.awaySince = min(awaySince, now) }
            return
        }
        guard state == .present, elapsed > 0, elapsed <= Self.maximumObservationGap else { return }
        if let last = intervals.last, last.end == cursor {
            intervals[intervals.count - 1] = DateInterval(start: last.start, end: now)
        } else {
            intervals.append(DateInterval(start: cursor, end: now))
        }
    }

    /// 到点提醒只在收工时已经在场时出现。
    func hasBeenPresent(since date: Date) -> Bool {
        state == .present && transition <= date
    }

    func elapsed(since start: Date) -> TimeInterval {
        intervals.reduce(0) { $0 + max(0, $1.end.timeIntervalSince(max(start, $1.start))) }
    }

    mutating func discard(before start: Date) {
        intervals = intervals.compactMap { interval in
            guard interval.end > start else { return nil }
            return DateInterval(start: max(start, interval.start), end: interval.end)
        }
    }
}
