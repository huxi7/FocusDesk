/**
 * [INPUT]: 依赖 L10n、FocusHistory 的逐日历史与尺子、TimeMath 的单日分类汇总、快照的仪式账本。
 * [OUTPUT]: 提供只含事实的达成庆祝 Celebration、仪式面板事实 RitualSummary，
 *           以及三个呈现协议；仪式协议公开试播占用与工作区替换后的重置。
 * [POS]: 正向反馈的值契约。规则在 RitualRule，副作用在 App 的反馈协调器，呈现在 Platform 与 Features。
 *        这里只陈述事实，不写评价；没达标时不产生任何负面字段。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

// MARK: - 达成庆祝

/// 今日目标跨过百分之百的那一刻。每个统计日至多一次。
struct Celebration: Equatable, Sendable {
    var day: CalendarDay
    /// 含当天的连续天数。
    var streakDays: Int
    /// 历史上第一次达到当前目标。
    var isFirstAchievement: Bool

    var title: String { L10n.text("今日目标达成", "Goal reached") }

    /// 日常达成没有副文案。连续天数平时只在仪式面板出现。
    var detail: String? {
        if isFirstAchievement { return L10n.text("第一次达成每日目标", "First daily goal") }
        if RitualRule.streakMilestones.contains(streakDays) { return L10n.text("连续第 \(streakDays) 天", "\(streakDays)-day streak") }
        return nil
    }
}

/// 菜单栏外壳呈现达成脉冲。约两秒三拍，用系统强调色；与逐秒刷新串行。
@MainActor
protocol GoalPulsePresenting: AnyObject {
    func pulseGoalAchieved()
}

/// 达成小卡：屏幕右上角，非激活，不可交互；每天同一动画和尺寸，读完文字后收起。
@MainActor
protocol CelebrationPresenting: AnyObject {
    func presentCelebration(_ celebration: Celebration)
}

/// 仪式面板：非激活，不自动消失，没有输入。
@MainActor
protocol RitualPresenting: AnyObject {
    /// 试播持有面板期间，真实求值不得呈现、收起或收束它。
    var isPreviewing: Bool { get }
    /// 呈现或更新仪式。同一统计日重复调用只更新事实，不重新抢占位置。
    /// 日常浮窗或提醒浮窗可见时暂不显示，由调用方在下一次求值时重试。
    func presentRitual(_ summary: RitualSummary)
    /// 仪式条件消失时收起。用户点击过面板、面板持有键盘时保留。
    func dismissRitual()
    /// 工作区已替换：丢弃旧真实仪式与让位中的副本，正在试播的示例保持不变。
    func resetRitual()
    /// 用户点击“收束今天”或关闭面板：关闭即完成。
    /// 参数是被收束的统计日。返回 true 表示已保存，面板随后收起；
    /// 返回 false 时面板保留，错误由控制器统一呈现。
    var onCompleteRitual: ((CalendarDay) -> Bool)? { get set }
}

extension RitualPresenting {
    /// 只提供真实仪式的呈现方无需实现开发预览。
    var isPreviewing: Bool { false }
    func resetRitual() { dismissRitual() }
}

// MARK: - 日结束仪式

/// 仪式面板显示的全部事实。由某个统计日的历史派生，不落盘。
struct RitualSummary: Equatable, Sendable {
    enum RecordNote: Equatable, Sendable {
        /// 超过此前所有日子。
        case newRecord
        /// 在此前的日子里排第二或第三。
        case rank(Int)
    }

    struct CategoryShare: Equatable, Identifiable, Sendable {
        var categoryID: UUID?
        var name: String
        var colorToken: String?
        var seconds: TimeInterval
        var id: String { categoryID?.uuidString ?? "uncategorized" }
    }

    /// 被收束的统计日。
    var day: CalendarDay
    /// 次日补做前一天的仪式。
    var isMakeup: Bool
    /// 全部分类的投入。
    var total: TimeInterval
    /// 目标范围内的投入。
    var measured: TimeInterval
    var targetSeconds: TimeInterval
    var floorSeconds: TimeInterval
    /// 目标停用或未设置时为 nil，面板不画进度环。
    var progress: Double?
    var level: FocusDayLevel
    /// 前一个统计日的全部投入。前一天未记录时为 nil，面板不写差值。
    var previousTotal: TimeInterval?
    /// 按投入降序，供分类色条使用。
    var categories: [CategoryShare]
    /// 含当天的连续天数。当天未达保底时为 nil，面板不提连续，也不提中断。
    var streakDays: Int?
    var recordNote: RecordNote?

    init(snapshot: WorkspaceSnapshot, history: FocusHistory, day: CalendarDay, now: Date) {
        let entry = history.days[day] ?? FocusHistory.Day()
        let yardstick = history.yardstick
        self.day = day
        isMakeup = day < history.today
        total = entry.total
        measured = entry.measured
        targetSeconds = yardstick.targetSeconds
        floorSeconds = yardstick.floorSeconds
        progress = yardstick.isGoalEnabled && yardstick.targetSeconds > 0
            ? min(1, max(0, entry.measured / yardstick.targetSeconds)) : nil
        level = history.level(of: day)
        previousTotal = history.days[day.adding(days: -1)]?.total
        let boundary = DayBoundary(snapshot)
        categories = TimeMath.summary(snapshot: snapshot, on: boundary.start(of: day), now: now).categories.map { item in
            CategoryShare(categoryID: item.categoryID, name: item.name,
                          colorToken: snapshot.categories.first { $0.id == item.categoryID }?.colorToken,
                          seconds: item.duration)
        }
        streakDays = history.reachedFloor(day) ? history.streak(asOf: day) : nil
        // 历史太短时名次没有意义，不宣布纪录。
        let earlierDays = history.days.keys.filter { $0 < day }.count
        if earlierDays >= RitualRule.recordHistoryDays, let rank = history.rank(of: day) {
            recordNote = rank == 1 ? .newRecord : (rank <= 3 ? .rank(rank) : nil)
        } else {
            recordNote = nil
        }
    }
}
