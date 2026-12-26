/**
 * [INPUT]: 依赖 DayBoundary 的统计日区间、每日目标的范围与阈值、完整快照的片段。
 * [OUTPUT]: 提供目标分类范围、衡量尺子 FocusYardstick、档位 FocusDayLevel 与全量逐日历史 FocusHistory；
 *           由历史派生档位、保底判断、连续天数与单日名次。
 * [POS]: 正向反馈的唯一派生入口。日结束仪式与达成庆祝共用同一份历史。回顾按尺子筛选分类和匹配目标线。
 *        只读取片段，不存重复累计。逐日总量与 TimeMath.summary 同一口径。
 *        各统计日均按当前目标衡量。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

// MARK: - 尺子

/// 一个统计日的投入档位。仪式事实与连续天数使用同一把尺子。
enum FocusDayLevel: Int, Comparable, CaseIterable, Sendable {
    /// 未记录。空白只表示未记录，不表示失败。
    case none
    /// 有专注，低于保底。
    case started
    /// 达到保底，低于保底与目标的中点。
    case floor
    /// 达到中点，低于目标。
    case near
    /// 达到目标。
    case goal

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// 衡量历史日的尺子：当前每日目标的分类范围、保底与目标。
/// 没有目标时取 DailyGoal 的默认值与全部分类。停用的目标保留配置，只关闭达成反馈。
struct FocusYardstick: Equatable, Sendable {
    let floorSeconds: TimeInterval
    let targetSeconds: TimeInterval
    /// nil 表示全部分类。
    let categoryIDs: Set<UUID>?
    /// 目标启用时才有菜单栏目标环与达成庆祝。
    let isGoalEnabled: Bool
    /// 回顾菜单只为启用且指定分类的目标提供独立入口。
    var activeCategoryIDs: Set<UUID>? { isGoalEnabled ? categoryIDs : nil }

    init(_ snapshot: WorkspaceSnapshot) {
        let goal = snapshot.dailyGoal ?? DailyGoal()
        targetSeconds = goal.targetSeconds
        floorSeconds = min(goal.floorSeconds, goal.targetSeconds)
        categoryIDs = goal.categoryIDs.map(Set.init)
        isGoalEnabled = snapshot.dailyGoal?.isEnabled == true
    }

    func includes(_ categoryID: UUID?) -> Bool {
        guard let categoryIDs else { return true }
        return categoryID.map(categoryIDs.contains) ?? false
    }

    func level(for seconds: TimeInterval) -> FocusDayLevel {
        guard seconds > 0 else { return .none }
        if seconds >= targetSeconds { return .goal }
        if seconds < floorSeconds { return .started }
        return seconds < (floorSeconds + targetSeconds) / 2 ? .floor : .near
    }

    /// 回顾筛选与目标统计的分类范围完全相同时，返回目标时长。
    /// 范围不同则筛选后的时长与目标不是同一口径，返回 nil，图表不画目标线。
    func target(matching filter: ReviewFilter) -> TimeInterval? {
        guard isGoalEnabled else { return nil }
        switch filter {
        case .all: return categoryIDs == nil ? targetSeconds : nil
        case .dailyGoal: return targetSeconds
        case .uncategorized: return nil
        case .category(let id): return categoryIDs == [id] ? targetSeconds : nil
        }
    }
}

// MARK: - 逐日历史

struct FocusHistory: Equatable, Sendable {
    struct Day: Equatable, Sendable {
        /// 全部分类的投入。
        var total: TimeInterval = 0
        /// 尺子范围内的投入。档位、连续天数与达成判断读取它。
        var measured: TimeInterval = 0
    }

    let yardstick: FocusYardstick
    /// now 所在的统计日。
    let today: CalendarDay
    /// 只包含有投入的统计日。
    let days: [CalendarDay: Day]

    /// 单遍扫描全部片段，跨日片段按统计日切分。开放片段截至 now。
    /// 片段大多与上一个片段同日，统计日区间只在换日时重算。
    init(snapshot: WorkspaceSnapshot, now: Date) {
        let boundary = DayBoundary(snapshot)
        let yardstick = FocusYardstick(snapshot)
        var days: [CalendarDay: Day] = [:]
        var cached: (day: CalendarDay, interval: DateInterval)?
        for session in snapshot.sessions {
            let measured = yardstick.includes(session.categoryID)
            for segment in session.segments {
                let end = segment.endedAt ?? now
                guard segment.startedAt.timeIntervalSinceReferenceDate.isFinite,
                      end.timeIntervalSinceReferenceDate.isFinite, end > segment.startedAt else { continue }
                var cursor = segment.startedAt
                var day: CalendarDay
                var interval: DateInterval
                if let cached, cursor >= cached.interval.start, cursor < cached.interval.end {
                    (day, interval) = cached
                } else {
                    day = boundary.day(containing: cursor)
                    interval = boundary.interval(of: day)
                }
                while cursor < end {
                    let sliceEnd = min(end, interval.end)
                    guard sliceEnd > cursor else { break }
                    let seconds = sliceEnd.timeIntervalSince(cursor)
                    days[day, default: Day()].total += seconds
                    if measured { days[day, default: Day()].measured += seconds }
                    cursor = sliceEnd
                    if cursor < end {
                        day = day.adding(days: 1)
                        interval = boundary.interval(of: day)
                    }
                }
                cached = (day, interval)
            }
        }
        self.yardstick = yardstick
        self.today = boundary.day(containing: now)
        self.days = days
    }
}

// MARK: - 派生

extension FocusHistory {
    /// 有投入但都在尺子范围之外的日子记为 started，不显示为未记录。
    func level(of day: CalendarDay) -> FocusDayLevel {
        guard let entry = days[day] else { return .none }
        return max(.started, yardstick.level(for: entry.measured))
    }

    /// 尺子范围内的投入达到保底。
    func reachedFloor(_ day: CalendarDay) -> Bool {
        let seconds = days[day]?.measured ?? 0
        return seconds > 0 && seconds >= yardstick.floorSeconds
    }

    /// 截至 day 的连续天数，回溯全部历史。day 默认为今天；当天未达保底不算中断，从前一天算起。
    func streak(asOf day: CalendarDay? = nil) -> Int {
        let asOf = day ?? today
        var cursor = reachedFloor(asOf) ? asOf : asOf.adding(days: -1)
        var count = 0
        while reachedFloor(cursor) {
            count += 1
            cursor = cursor.adding(days: -1)
        }
        return count
    }

    /// day 的全部投入在它之前的日子里排第几。并列不算超过。day 没有投入时为 nil。
    func rank(of day: CalendarDay) -> Int? {
        guard let seconds = days[day]?.total, seconds > 0 else { return nil }
        return days.filter { $0.key < day && $0.value.total >= seconds }.count + 1
    }
}
