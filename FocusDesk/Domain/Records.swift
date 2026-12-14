/**
 * [INPUT]: 依赖 L10n、Foundation、计划值类型、分类颜色令牌、日界默认值、提醒偏好和 ReminderLedger 的恢复账本。
 * [OUTPUT]: 提供双语恢复原因和含最近事项移除标记的 V5 工作区快照；读取 V1–V4 时补齐分类颜色、仪式账本、提醒、计划与到达默认值。
 * [POS]: Domain 的数据契约；存储模型不得越过此边界。统计时区与日界共同决定统计日。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum SessionStatus: String, Codable, Sendable { case running, paused, ended }
enum RecordSource: String, Codable, Sendable { case timer, manual }

struct CategoryRecord: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var isArchived: Bool = false
    /// 分类颜色令牌；nil 表示尚未分配，界面按系统灰呈现。
    var colorToken: String? = nil
}

struct SegmentRecord: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var sessionID: UUID
    var startedAt: Date
    var endedAt: Date?
    var source: RecordSource = .timer
    var isEdited: Bool = false
}

struct SessionRecord: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var title: String
    var categoryID: UUID?
    var note: String = ""
    var status: SessionStatus
    var createdAt: Date
    var endedAt: Date?
    var updatedAt: Date
    var source: RecordSource = .timer
    var isEdited: Bool = false
    var segments: [SegmentRecord] = []
}

struct RecoveryRecord: Codable, Equatable, Sendable {
    var sessionID: UUID?
    var segmentID: UUID?
    var lastConfirmedAt: Date
    var cleanExit: Bool = false
    var runID: UUID = UUID()
    var pendingStart: Date?
    var pendingEnd: Date?
    var reason: String?
    static let unexpectedExit = "上次运行意外结束，请核对离线期间的工作时间。"
    static let clockChange = "系统时钟发生变化，已保留最后确认的时间。请核对待确认区间。"

    var localizedReason: String? {
        switch reason {
        case Self.unexpectedExit: L10n.text(Self.unexpectedExit, "FocusDesk quit unexpectedly. Review your time while it was closed.")
        case Self.clockChange: L10n.text(Self.clockChange, "The system clock changed. Review the time since the last checkpoint.")
        default: reason
        }
    }

    var isPending: Bool { pendingStart != nil && pendingEnd != nil }
}

/// 日结束仪式的账本。只记录已经发生的事实，不派生任何统计。
struct RitualState: Codable, Equatable, Sendable {
    /// 最近一次完成收束的统计日。
    var lastRitualDay: CalendarDay?
    /// 最近一次达成庆祝的统计日。
    var lastCelebratedDay: CalendarDay?
}

struct WorkspaceSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 5
    var schemaVersion: Int = Self.currentVersion
    var exportedAt: Date
    var timeZoneIdentifier: String
    /// 日界小时 H：统计日从 H:00 开始。
    var dayStartHour: Int = DayBoundary.defaultStartHour
    var categories: [CategoryRecord] = []
    var sessions: [SessionRecord] = []
    /// 已从最近事项移除的历史记录；同名的新记录自动进入列表。
    var hiddenRecentSessionIDs: Set<UUID> = []
    var recovery: RecoveryRecord?
    var dailyGoal: DailyGoal?
    var countdowns: [CountdownRecord] = []
    var reminderPreferences = ReminderPreferences()
    /// 按统计日升序，每日至多一条；修改日界按原始到达时刻重新归日。
    var arrivals: [ArrivalRecord] = []
    /// 按统计日保存的提醒账本。切换日界不重归日账本。
    var reminderLedger: [ReminderDayLedger] = []
    /// V5 引入。RitualRule 读取，completeRitual 与 markCelebrated 写入。
    var ritualState = RitualState()

    /// 收工钟点；没有目标配置时取默认值。目标停用时仍然有效。
    var endOfDayMinutes: Int { dailyGoal?.endOfDayMinutes ?? DailyGoal.defaultEndOfDayMinutes }

    static func empty(now: Date = Date(), timeZone: TimeZone = .current) -> Self {
        Self(exportedAt: now, timeZoneIdentifier: timeZone.identifier)
    }
}

struct TimeRange: Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var start: Date
    var end: Date
}

struct SessionDraft: Sendable {
    var title: String
    var categoryID: UUID?
    var note: String = ""
    var ranges: [TimeRange]
}

struct CategoryTotal: Identifiable, Equatable {
    var categoryID: UUID?
    var name: String
    var duration: TimeInterval
    var id: String { categoryID?.uuidString ?? "uncategorized" }
}

struct DailySummary {
    var total: TimeInterval
    var categories: [CategoryTotal]
    var sessions: [SessionRecord]
}

// MARK: - 旧版备份兼容

extension WorkspaceSnapshot {
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, exportedAt, timeZoneIdentifier, dayStartHour, categories, sessions, recovery, dailyGoal, countdowns
        case reminderPreferences, arrivals, reminderLedger, ritualState, hiddenRecentSessionIDs
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(Int.self, forKey: .schemaVersion)
        guard (1...Self.currentVersion).contains(version) else {
            throw FocusDeskError.invalid(L10n.text("备份版本不受支持。", "Unsupported backup version."))
        }
        schemaVersion = Self.currentVersion
        exportedAt = try values.decode(Date.self, forKey: .exportedAt)
        timeZoneIdentifier = try values.decode(String.self, forKey: .timeZoneIdentifier)
        dayStartHour = version < 3 ? DayBoundary.defaultStartHour : try values.decode(Int.self, forKey: .dayStartHour)
        var decodedCategories = try values.decode([CategoryRecord].self, forKey: .categories)
        // V5 之前没有颜色令牌，按创建顺序补齐，与 SQLite 迁移同一条规则。
        if version < 5 { CategoryPalette.assignMissing(&decodedCategories) }
        categories = decodedCategories
        sessions = try values.decode([SessionRecord].self, forKey: .sessions)
        hiddenRecentSessionIDs = try values.decodeIfPresent(Set<UUID>.self, forKey: .hiddenRecentSessionIDs) ?? []
        recovery = try values.decodeIfPresent(RecoveryRecord.self, forKey: .recovery)
        dailyGoal = try values.decodeIfPresent(DailyGoal.self, forKey: .dailyGoal)
        countdowns = version == 1 ? [] : try values.decode([CountdownRecord].self, forKey: .countdowns)
        // 旧备份补齐默认值；存在的字段仍须通过完整校验。
        reminderPreferences = try values.decodeIfPresent(ReminderPreferences.self, forKey: .reminderPreferences) ?? ReminderPreferences()
        // 旧备份里的 nextFirstTask 键不再读取：日结束仪式只收束当天。
        arrivals = try values.decodeIfPresent([ArrivalRecord].self, forKey: .arrivals) ?? []
        reminderLedger = try values.decodeIfPresent([ReminderDayLedger].self, forKey: .reminderLedger) ?? []
        ritualState = try values.decodeIfPresent(RitualState.self, forKey: .ritualState) ?? RitualState()
    }
}
