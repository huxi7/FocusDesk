/**
 * [INPUT]: 依赖 Foundation、CalendarDay 与 ReminderContract 的提醒种类。
 * [OUTPUT]: 提供统计日账本、暂停身份、轮次与配速缓存值类型，以及完整账本校验。
 * [POS]: 保存已确认在场时长和提醒身份。旧通知与额度字段仍可解码。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct ReminderDayLedger: Codable, Equatable, Sendable {
    var day: CalendarDay
    var notificationIDs: [UUID] = []
    var panelIDs: [UUID] = []
    var executedRounds = 0
    var ignoredRounds = 0
    var startDismissed = false
    var hasFocused = false
    var wrapUpAttempted = false
    var ignoredPause: ReminderPauseIdentity?
    var activeRound: ReminderRoundLedger?
    var wrapUpRound: ReminderRoundLedger?
    var snoozedPresenceSeconds: TimeInterval?
    var snoozedPause: ReminderPauseIdentity?
    var automaticPace: ReminderPaceLedger?
}

struct ReminderPauseIdentity: Codable, Equatable, Sendable {
    var sessionID: UUID
    var pausedAt: Date
}

/// 旧版本的持久级别。现行引擎只写浮窗已就绪或空值。
enum ReminderLevel: Int, Codable, Sendable {
    case menuBar = 1, notification, panel
}

struct ReminderRoundLedger: Codable, Equatable, Sendable {
    var id: UUID
    var kind: ReminderKind
    var sessionID: UUID?
    var contextAt: Date
    var level: ReminderLevel?
    var confirmedPresenceSeconds: TimeInterval
    var promotedPresenceSeconds: TimeInterval?
    var isImmediate: Bool
    var notificationAttempted: Bool
    var panelAttempted: Bool
}

struct ReminderPaceLedger: Codable, Equatable, Sendable {
    var timeZoneIdentifier: String
    var dayStartHour: Int
    var endOfDayMinutes: Int
    var categoryIDs: [UUID]?
    var attention: Double
    var critical: Double
    var isFallback: Bool
}

enum ReminderLedgerValidation {
    static func validate(_ ledger: [ReminderDayLedger]) throws {
        guard Set(ledger.map(\.day)).count == ledger.count else { throw invalid("提醒账本统计日重复。") }
        for entry in ledger {
            guard entry.day.isValid, entry.executedRounds >= 0, entry.ignoredRounds >= 0 else {
                throw invalid("提醒账本日期或轮次计数无效。")
            }
            guard entry.notificationIDs.count <= 8, entry.panelIDs.count <= 3,
                  Set(entry.notificationIDs).count == entry.notificationIDs.count,
                  Set(entry.panelIDs).count == entry.panelIDs.count else {
                throw invalid("每日提醒额度超限或提醒 ID 重复。")
            }
            if let pause = entry.ignoredPause { try date(pause.pausedAt) }
            if let seconds = entry.snoozedPresenceSeconds { try presence(seconds) }
            if let pause = entry.snoozedPause {
                guard entry.snoozedPresenceSeconds != nil else { throw invalid("暂停稍后缺少在场时长。") }
                try date(pause.pausedAt)
            }
            if let round = entry.activeRound {
                guard round.kind != .wrapUp else { throw invalid("普通提醒轮次不能使用收工种类。") }
                try validate(round)
            }
            if let round = entry.wrapUpRound {
                guard round.kind == .wrapUp, round.id != entry.activeRound?.id else {
                    throw invalid("收工轮次种类或 ID 无效。")
                }
                try validate(round)
            }
            if let pace = entry.automaticPace {
                guard TimeZone(identifier: pace.timeZoneIdentifier) != nil,
                      DayBoundary.startHours.contains(pace.dayStartHour),
                      (0..<1440).contains(pace.endOfDayMinutes),
                      pace.endOfDayMinutes != pace.dayStartHour * 60 else {
                    throw invalid("自动配速缓存的统计口径无效。")
                }
                guard pace.attention.isFinite, pace.critical.isFinite,
                      (0...1).contains(pace.attention), (0...1).contains(pace.critical),
                      pace.attention < pace.critical else {
                    throw invalid("自动配速分界应满足 0 ≤ 橙线 < 红线 ≤ 1。")
                }
                if let ids = pace.categoryIDs {
                    guard !ids.isEmpty, Set(ids).count == ids.count else { throw invalid("自动配速缓存的分类范围无效。") }
                }
            }
        }
    }

    private static func validate(_ round: ReminderRoundLedger) throws {
        try date(round.contextAt)
        try presence(round.confirmedPresenceSeconds)
        if let seconds = round.promotedPresenceSeconds {
            try presence(seconds)
            guard seconds <= round.confirmedPresenceSeconds else { throw invalid("提醒升级时长超出已确认在场时长。") }
        }
        guard (round.kind != .pause || round.sessionID != nil),
              (round.kind == .pause || round.sessionID == nil) else {
            throw invalid("提醒轮次的事项上下文无效。")
        }
    }

    private static func date(_ value: Date) throws {
        guard value.timeIntervalSinceReferenceDate.isFinite else { throw invalid("提醒账本时间无效。") }
    }

    private static func presence(_ seconds: TimeInterval) throws {
        guard seconds.isFinite, seconds >= 0 else { throw invalid("提醒在场时长须为有限非负数。") }
    }

    private static func invalid(_ message: String) -> FocusDeskError { .invalid(message) }
}
