/**
 * [INPUT]: 依赖 L10n、公历日期、统计日收工时刻与目标分类投入。
 * [OUTPUT]: 提供日期倒计时、每日目标、最晚开始时刻与暂停余量。
 * [POS]: 计划独立于计时状态。GoalPauseWindow 以完整目标推算收工前的余量。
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
        if days == 0 { return L10n.text("就是今天", "Today") }
        if AppLanguage.current == .english && abs(days) == 1 { return days > 0 ? "1 day left" : "1 day ago" }
        return days > 0 ? L10n.text("还剩 \(days) 天", "\(days) days left") : L10n.text("已过 \(-days) 天", "\(-days) days ago")
    }
}

struct DailyGoal: Codable, Equatable, Sendable {
    static let durationRange: ClosedRange<TimeInterval> = 900...86400
    static let durationStep: TimeInterval = 900
    static let defaultFloorSeconds: TimeInterval = 2 * 3600
    static let defaultEndOfDayMinutes = 23 * 60 + 30

    var targetSeconds: TimeInterval = 6 * 3600
    /// nil 表示全部分类；空数组不构成有效目标。
    var categoryIDs: [UUID]?
    var isEnabled = true
    /// 保底时长，统计分类与目标相同。目标不可达时，菜单栏改为提示保底。
    var floorSeconds: TimeInterval = Self.defaultFloorSeconds
    /// 收工钟点，自午夜起的分钟数，按统计日解释（见 DayBoundary.endOfDay）。
    /// 它决定提醒时段，目标停用时仍然有效。
    var endOfDayMinutes = Self.defaultEndOfDayMinutes

    init(targetSeconds: TimeInterval = 6 * 3600, categoryIDs: [UUID]? = nil, isEnabled: Bool = true,
         floorSeconds: TimeInterval? = nil, endOfDayMinutes: Int = Self.defaultEndOfDayMinutes) {
        self.targetSeconds = targetSeconds
        self.categoryIDs = categoryIDs
        self.isEnabled = isEnabled
        self.floorSeconds = floorSeconds ?? min(Self.defaultFloorSeconds, targetSeconds)
        self.endOfDayMinutes = endOfDayMinutes
    }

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

/// 暂停期间已计入的时长固定。余量向下取整，缺口向上取整。
struct GoalPauseWindow: Sendable {
    enum Balance: Equatable, Sendable {
        case rest(minutes: Int)
        case justEnough
        case shortfall(minutes: Int)
    }

    let latestStart: Date
    let cutoff: Date

    init?(goal: DailyGoal, counted: TimeInterval, now: Date, boundary: DayBoundary) {
        guard goal.isEnabled, DailyGoal.durationRange.contains(goal.targetSeconds),
              counted >= 0, counted < goal.targetSeconds else { return nil }
        cutoff = boundary.endOfDay(boundary.day(containing: now), minutes: goal.endOfDayMinutes)
        guard cutoff > now else { return nil }
        latestStart = cutoff.addingTimeInterval(counted - goal.targetSeconds)
    }

    func balance(at now: Date) -> Balance? {
        guard now < cutoff else { return nil }
        let spare = latestStart.timeIntervalSince(now)
        if spare == 0 { return .justEnough }
        if spare > 0 { return .rest(minutes: Int(spare / 60)) }
        return .shortfall(minutes: Int((-spare / 60).rounded(.up)))
    }
}

extension DailyGoal {
    private enum CodingKeys: String, CodingKey {
        case targetSeconds, categoryIDs, isEnabled, floorSeconds, endOfDayMinutes
    }

    /// 缺失保底兼容小目标；显式值不修剪，由保存与导入边界校验。
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        targetSeconds = try values.decode(TimeInterval.self, forKey: .targetSeconds)
        categoryIDs = try values.decodeIfPresent([UUID].self, forKey: .categoryIDs)
        isEnabled = try values.decode(Bool.self, forKey: .isEnabled)
        floorSeconds = try values.decodeIfPresent(TimeInterval.self, forKey: .floorSeconds) ?? min(Self.defaultFloorSeconds, targetSeconds)
        endOfDayMinutes = try values.decodeIfPresent(Int.self, forKey: .endOfDayMinutes) ?? Self.defaultEndOfDayMinutes
    }
}

enum FocusPlanValidation {
    static func validate(_ snapshot: WorkspaceSnapshot) throws {
        if let goal = snapshot.dailyGoal {
            guard goal.targetSeconds.isFinite, DailyGoal.durationRange.contains(goal.targetSeconds) else {
                throw FocusDeskError.invalid(L10n.text("每日目标应在 15 分钟到 24 小时之间。", "Set a daily goal between 15 minutes and 24 hours."))
            }
            guard goal.floorSeconds.isFinite, goal.floorSeconds >= DailyGoal.durationRange.lowerBound,
                  goal.floorSeconds <= goal.targetSeconds else {
                throw FocusDeskError.invalid(L10n.text("保底应在 15 分钟到目标时长之间。", "Set a minimum between 15 minutes and your daily goal."))
            }
            if let ids = goal.categoryIDs {
                guard !ids.isEmpty, Set(ids).count == ids.count,
                      ids.allSatisfy({ id in snapshot.categories.contains { $0.id == id } }) else {
                    throw FocusDeskError.invalid(L10n.text("请为每日目标选择有效分类。", "Choose valid categories for the daily goal."))
                }
            }
        }
        guard (0..<1440).contains(snapshot.endOfDayMinutes), snapshot.endOfDayMinutes != snapshot.dayStartHour * 60 else {
            throw FocusDeskError.invalid(L10n.text("收工时间应在 00:00 到 23:59 之间，且不能等于一天开始时间。", "Choose a wrap-up time from 00:00 to 23:59 that differs from the start of your day."))
        }
        guard Set(snapshot.countdowns.map(\.id)).count == snapshot.countdowns.count else {
            throw FocusDeskError.invalid(L10n.text("倒计时 ID 重复。", "Duplicate countdown ID."))
        }
        guard snapshot.countdowns.filter({ $0.isPinned && !$0.isArchived }).count <= 2 else {
            throw FocusDeskError.invalid(L10n.text("主面板最多置顶两个倒计时，请先取消一个置顶。", "You can pin up to two countdowns. Unpin one first."))
        }
        for record in snapshot.countdowns {
            guard !record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FocusDeskError.invalid(L10n.text("请输入倒计时名称。", "Enter a countdown name."))
            }
            guard record.startDay.isValid, record.targetDay.isValid, record.startDay <= record.targetDay else {
                throw FocusDeskError.invalid(L10n.text("截止日期不能早于开始日期。", "The target date can’t precede the start date."))
            }
        }
    }
}
