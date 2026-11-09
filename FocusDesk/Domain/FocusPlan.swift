/**
 * [INPUT]: 依赖 DayBoundary 的 CalendarDay、分类标识和片段统计。
 * [OUTPUT]: 提供日期倒计时、每日目标及其纯计算规则。
 * [POS]: 计划独立于计时状态；日期进度只表示时间流逝。倒计时的“今天”由调用方按统计日传入。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct CountdownRecord: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var startDay: CalendarDay
    var targetDay: CalendarDay
    var isPinned = true
    var isArchived = false

    func remainingDays(on today: CalendarDay) -> Int { today.days(until: targetDay) }

    func elapsedProgress(on today: CalendarDay) -> Double {
        let total = startDay.days(until: targetDay)
        guard total > 0 else { return today < targetDay ? 0 : 1 }
        return min(1, max(0, Double(startDay.days(until: today)) / Double(total)))
    }

    func remainingLabel(on today: CalendarDay) -> String {
        let days = remainingDays(on: today)
        if days == 0 { return "就是今天" }
        return days > 0 ? "还剩 \(days) 天" : "已过 \(-days) 天"
    }
}

struct DailyGoal: Codable, Equatable, Sendable {
    var targetSeconds: TimeInterval = 6 * 3600
    /// nil 表示全部分类；空数组不构成有效目标。
    var categoryIDs: [UUID]?
    var isEnabled = true

    func duration(snapshot: WorkspaceSnapshot, on date: Date, now: Date) -> TimeInterval {
        let summary = TimeMath.summary(snapshot: snapshot, on: date, now: now)
        guard let categoryIDs else { return summary.total }
        return summary.categories.filter { $0.categoryID.map(categoryIDs.contains) == true }.reduce(0) { $0 + $1.duration }
    }

    func progress(for seconds: TimeInterval) -> Double {
        guard targetSeconds > 0 else { return 0 }
        return min(1, max(0, seconds / targetSeconds))
    }
}

enum FocusPlanValidation {
    static func validate(_ snapshot: WorkspaceSnapshot) throws {
        if let goal = snapshot.dailyGoal {
            guard goal.targetSeconds.isFinite, (900...86400).contains(goal.targetSeconds) else {
                throw FocusDeskError.invalid("每日目标应在 15 分钟到 24 小时之间。")
            }
            if let ids = goal.categoryIDs {
                guard !ids.isEmpty, Set(ids).count == ids.count,
                      ids.allSatisfy({ id in snapshot.categories.contains { $0.id == id } }) else {
                    throw FocusDeskError.invalid("请为每日目标选择有效分类。")
                }
            }
        }
        guard Set(snapshot.countdowns.map(\.id)).count == snapshot.countdowns.count else {
            throw FocusDeskError.invalid("倒计时 ID 重复。")
        }
        guard snapshot.countdowns.filter({ $0.isPinned && !$0.isArchived }).count <= 2 else {
            throw FocusDeskError.invalid("主面板最多置顶两个倒计时，请先取消一个置顶。")
        }
        for record in snapshot.countdowns {
            guard !record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FocusDeskError.invalid("请输入倒计时名称。")
            }
            guard record.startDay.isValid, record.targetDay.isValid, record.startDay <= record.targetDay else {
                throw FocusDeskError.invalid("截止日期不能早于开始日期。")
            }
        }
    }
}
