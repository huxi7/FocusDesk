/**
 * [INPUT]: 依赖 Foundation、FocusPlan 的计划值类型与 DayBoundary 的日界默认值。
 * [OUTPUT]: 提供 V3 工作区快照；兼容读取 V1、V2 备份，缺失的日界取 04:00。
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
    static let currentVersion = 3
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
    }
}
