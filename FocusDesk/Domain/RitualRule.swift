/**
 * [INPUT]: 依赖快照的仪式账本、每日目标、收工钟点与计时状态，DayBoundary 的统计日，FocusHistory 的逐日历史。
 * [OUTPUT]: 提供日结束仪式的到期判断、手动收束资格、达成庆祝判断与连续天数文案节点。
 * [POS]: 正向反馈的纯规则。只读取快照与历史，不执行副作用；App 的反馈协调器先保存账本再呈现。
 *        仪式触发时刻就是收工钟点，不另设时刻。激励只由真实专注驱动：没有专注的日子不触发仪式。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum RitualRule {
    /// 此前有投入的日子达到这个数量，才宣布纪录与名次。
    static let recordHistoryDays = 7
    /// 连续天数到达这些数字时，小卡多一行事实；动画与尺寸不变。
    static let streakMilestones: Set<Int> = [7, 30, 100]

    // MARK: - 日结束仪式

    /// 需要呈现仪式的统计日；nil 表示当前不呈现。条件消失后呈现方收起面板，条件恢复后再次呈现。
    /// T1：已过今天的收工钟点，今天有专注且未收束。
    /// T2：昨天有专注且未收束。只在今天之内有效，过期丢弃，不堆积。
    /// 两者都要求没有进行中或暂停中的记录，也没有待确认的时间。T1 优先于 T2。
    static func dueDay(snapshot: WorkspaceSnapshot, history: FocusHistory, now: Date) -> CalendarDay? {
        guard isIdle(snapshot) else { return nil }
        let boundary = DayBoundary(snapshot)
        let today = boundary.day(containing: now)
        if canWrapUp(today, total: history.days[today]?.total ?? 0, snapshot: snapshot),
           now >= boundary.endOfDay(today, minutes: snapshot.endOfDayMinutes) {
            return today
        }
        let yesterday = today.adding(days: -1)
        return canWrapUp(yesterday, total: history.days[yesterday]?.total ?? 0, snapshot: snapshot) ? yesterday : nil
    }

    /// 浮窗“收束今天”入口的显示条件：今天有专注、未收束、没有未结束的记录。不受收工钟点限制。
    /// todayTotal 是今天全部分类的投入，由调用方已有的单日汇总给出；这里不扫描历史。
    static func allowsManualWrapUp(snapshot: WorkspaceSnapshot, todayTotal: TimeInterval, now: Date) -> Bool {
        guard isIdle(snapshot) else { return false }
        return canWrapUp(DayBoundary(snapshot).day(containing: now), total: todayTotal, snapshot: snapshot)
    }

    /// 没有进行中或暂停中的记录，也没有待确认的时间。
    static func isIdle(_ snapshot: WorkspaceSnapshot) -> Bool {
        snapshot.recovery?.isPending != true && !snapshot.sessions.contains { $0.status != .ended }
    }

    private static func canWrapUp(_ day: CalendarDay, total: TimeInterval, snapshot: WorkspaceSnapshot) -> Bool {
        let wrapped = snapshot.ritualState.lastRitualDay.map { $0 >= day } ?? false
        return !wrapped && total > 0
    }

    // MARK: - 达成庆祝

    /// 逐秒路径上的廉价判断：目标启用，且今天尚未庆祝。不扫描历史。
    static func awaitsCelebration(snapshot: WorkspaceSnapshot, now: Date) -> Bool {
        guard snapshot.dailyGoal?.isEnabled == true, snapshot.recovery?.isPending != true else { return false }
        let today = DayBoundary(snapshot).day(containing: now)
        return snapshot.ritualState.lastCelebratedDay.map { $0 < today } ?? true
    }

    /// 今天的目标范围投入达到目标且尚未庆祝时，返回这次庆祝。调用方先保存账本，再呈现。
    static func celebration(snapshot: WorkspaceSnapshot, history: FocusHistory, now: Date) -> Celebration? {
        guard awaitsCelebration(snapshot: snapshot, now: now), let goal = snapshot.dailyGoal else { return nil }
        let today = history.today
        guard let measured = history.days[today]?.measured, measured >= goal.targetSeconds else { return nil }
        let achievedBefore = history.days.contains { $0.key != today && $0.value.measured >= goal.targetSeconds }
        return Celebration(day: today, streakDays: history.streak(), isFirstAchievement: !achievedBefore)
    }
}
