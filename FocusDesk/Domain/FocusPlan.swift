/**
 * [INPUT]: 依赖公历日期、分类标识和片段统计。
 * [OUTPUT]: 提供日期倒计时、每日目标及其纯计算规则。
 * [POS]: 计划独立于计时状态；日期进度只表示时间流逝。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct CalendarDay: Codable, Equatable, Comparable, Sendable {
    var year: Int
    var month: Int
    var day: Int

    init(_ date: Date, timeZone: TimeZone) {
        let parts = TimeMath.calendar(timeZone: timeZone).dateComponents([.year, .month, .day], from: date)
        year = parts.year ?? 2001
        month = parts.month ?? 1
        day = parts.day ?? 1
    }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    var storageValue: String { String(format: "%04d-%02d-%02d", year, month, day) }

    init(storageValue: String) throws {
        let parts = storageValue.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { throw FocusDeskError.invalid("日期格式无效。") }
        self.init(year: parts[0], month: parts[1], day: parts[2])
        guard isValid else { throw FocusDeskError.invalid("日期不存在。") }
    }

    func date(in timeZone: TimeZone) -> Date {
        TimeMath.calendar(timeZone: timeZone).date(from: DateComponents(year: year, month: month, day: day))
            ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    var isValid: Bool {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return false }
        let zone = TimeZone(secondsFromGMT: 0)!
        return CalendarDay(date(in: zone), timeZone: zone) == self
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.storageValue < rhs.storageValue }

    func days(until other: CalendarDay) -> Int {
        let zone = TimeZone(secondsFromGMT: 0)!
        return TimeMath.calendar(timeZone: zone).dateComponents([.day], from: date(in: zone), to: other.date(in: zone)).day ?? 0
    }
}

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
