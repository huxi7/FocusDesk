/**
 * [INPUT]: 依赖 Foundation、计划值类型、日界默认值、提醒偏好和 ReminderLedger 的恢复账本。
 * [OUTPUT]: 提供 V4 工作区快照；读取 V1–V3 时补齐提醒、计划与到达默认值。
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
    var isPending: Bool { pendingStart != nil && pendingEnd != nil }
}

struct WorkspaceSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 4
    var schemaVersion: Int = Self.currentVersion
    var exportedAt: Date
    var timeZoneIdentifier: String
    /// 日界小时 H：统计日从 H:00 开始。
    var dayStartHour: Int = DayBoundary.defaultStartHour
    var categories: [CategoryRecord] = []
    var sessions: [SessionRecord] = []
    var recovery: RecoveryRecord?
    var dailyGoal: DailyGoal?
    var countdowns: [CountdownRecord] = []
    var reminderPreferences = ReminderPreferences()
    var nextFirstTask: NextFirstTask?
    /// 按统计日升序，每日至多一条；修改日界按原始到达时刻重新归日。
    var arrivals: [ArrivalRecord] = []
    /// 实际统计日的额度历史；切换日界不重归日账本。
    var reminderLedger: [ReminderDayLedger] = []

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
        case reminderPreferences, nextFirstTask, arrivals, reminderLedger
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(Int.self, forKey: .schemaVersion)
        guard (1...Self.currentVersion).contains(version) else {
            throw FocusDeskError.invalid("备份版本不受支持。")
        }
        schemaVersion = Self.currentVersion
        exportedAt = try values.decode(Date.self, forKey: .exportedAt)
        timeZoneIdentifier = try values.decode(String.self, forKey: .timeZoneIdentifier)
        dayStartHour = version < 3 ? DayBoundary.defaultStartHour : try values.decode(Int.self, forKey: .dayStartHour)
        categories = try values.decode([CategoryRecord].self, forKey: .categories)
        sessions = try values.decode([SessionRecord].self, forKey: .sessions)
        recovery = try values.decodeIfPresent(RecoveryRecord.self, forKey: .recovery)
        dailyGoal = try values.decodeIfPresent(DailyGoal.self, forKey: .dailyGoal)
        countdowns = version == 1 ? [] : try values.decode([CountdownRecord].self, forKey: .countdowns)
        // 旧备份补齐默认值；存在的字段仍须通过完整校验。
        reminderPreferences = try values.decodeIfPresent(ReminderPreferences.self, forKey: .reminderPreferences) ?? ReminderPreferences()
        nextFirstTask = try values.decodeIfPresent(NextFirstTask.self, forKey: .nextFirstTask)
        arrivals = try values.decodeIfPresent([ArrivalRecord].self, forKey: .arrivals) ?? []
        reminderLedger = try values.decodeIfPresent([ReminderDayLedger].self, forKey: .reminderLedger) ?? []
    }
}
