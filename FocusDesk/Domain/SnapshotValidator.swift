/**
 * [INPUT]: 依赖业务快照、计划校验、ReminderLedgerValidation 和校验时刻。
 * [OUTPUT]: 校验引用（含最近事项标记）、状态、日界、分类颜色、提醒范围、到达、提醒账本和仪式账本的日期。
 * [POS]: 写入与导入的共同防线；到达时刻必须落在所标统计日的左闭右开区间。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum SnapshotValidator {
    static func validate(_ snapshot: WorkspaceSnapshot, now: Date) throws {
        try FocusPlanValidation.validate(snapshot)
        let latestAllowed = now.addingTimeInterval(TimingPolicy.serializationTolerance)
        guard snapshot.schemaVersion == WorkspaceSnapshot.currentVersion else { throw invalid("备份版本不受支持。") }
        guard TimeZone(identifier: snapshot.timeZoneIdentifier) != nil else { throw invalid("统计时区无效。") }
        guard DayBoundary.startHours.contains(snapshot.dayStartHour) else { throw invalid("一天开始时间应在 00:00 到 06:00 之间。") }
        guard snapshot.exportedAt.timeIntervalSince1970.isFinite else { throw invalid("备份日期无效。") }
        try validateReminders(snapshot, now: now)
        try ReminderLedgerValidation.validate(snapshot.reminderLedger)
        try unique(snapshot.categories.map(\.id), "分类")
        try unique(snapshot.sessions.map(\.id), "记录")
        if !snapshot.hiddenRecentSessionIDs.isEmpty,
           !snapshot.hiddenRecentSessionIDs.isSubset(of: snapshot.sessions.lazy.map(\.id)) {
            throw invalid("最近事项引用的记录不存在。")
        }
        let segments = snapshot.sessions.flatMap(\.segments)
        try unique(segments.map(\.id), "片段")
        let categoryIDs = Set(snapshot.categories.map(\.id))
        var names = Set<String>()
        for category in snapshot.categories {
            let name = category.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name == category.name, names.insert(normalizedName(name)).inserted else {
                throw invalid("分类名称为空或重复。")
            }
            guard CategoryPalette.isValid(category.colorToken) else { throw invalid("分类颜色无效。") }
            try validDate(category.createdAt)
            try validDate(category.updatedAt)
        }
        let active = snapshot.sessions.filter { $0.status != .ended }
        guard active.count <= 1 else { throw invalid("存在多条未结束记录。") }
        guard segments.filter({ $0.endedAt == nil }).count <= 1 else { throw invalid("存在多个运行片段。") }
        for session in snapshot.sessions {
            guard !session.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid("事项不能为空。") }
            if let id = session.categoryID, !categoryIDs.contains(id) { throw invalid("记录引用的分类不存在。") }
            try validDate(session.createdAt)
            try validDate(session.updatedAt)
            let openCount = session.segments.filter { $0.endedAt == nil }.count
            guard (session.status == .running && openCount == 1) || (session.status != .running && openCount == 0) else {
                throw invalid("计时状态与片段不一致。")
            }
            guard (session.status == .ended) == (session.endedAt != nil) else { throw invalid("记录结束状态不一致。") }
            if let ended = session.endedAt { try validDate(ended) }
            for segment in session.segments {
                guard segment.sessionID == session.id else { throw invalid("片段归属无效。") }
                try validDate(segment.startedAt)
                guard segment.startedAt <= latestAllowed else { throw invalid("不能记录未来的时间。") }
                if let end = segment.endedAt {
                    try validDate(end)
                    guard segment.startedAt < end else { throw invalid("结束时间必须晚于开始时间。") }
                    guard end <= latestAllowed else { throw invalid("不能记录未来的时间。") }
                    if let sessionEnd = session.endedAt, end > sessionEnd { throw invalid("片段超出记录结束时间。") }
                }
            }
        }
        let sorted = segments.sorted { $0.startedAt < $1.startedAt }
        for index in sorted.indices.dropFirst() {
            let previous = sorted[index - 1]
            guard let end = previous.endedAt, end <= sorted[index].startedAt else { throw invalid("专注片段不能重叠。") }
        }
        if let recovery = snapshot.recovery {
            try validDate(recovery.lastConfirmedAt)
            guard (recovery.pendingStart == nil) == (recovery.pendingEnd == nil) else { throw invalid("待确认区间不完整。") }
            if recovery.isPending {
                guard let start = recovery.pendingStart, let end = recovery.pendingEnd,
                      start <= end, let sessionID = recovery.sessionID,
                      start == recovery.lastConfirmedAt,
                      active.first?.id == sessionID, active.first?.status == .paused else { throw invalid("恢复状态无效。") }
                try validDate(start)
                try validDate(end)
                guard recovery.segmentID == nil else { throw invalid("待确认记录仍引用运行片段。") }
                guard segments.allSatisfy({ segment in
                    guard let closed = segment.endedAt else { return false }
                    return closed <= start || segment.startedAt >= end || start == end
                }) else { throw invalid("待确认区间与已记录片段重叠。") }
            } else if let running = active.first, running.status == .running {
                guard recovery.sessionID == running.id,
                      let segment = running.segments.first(where: { $0.endedAt == nil }),
                      recovery.segmentID == segment.id, recovery.lastConfirmedAt >= segment.startedAt,
                      recovery.lastConfirmedAt <= latestAllowed,
                      recovery.lastConfirmedAt <= snapshot.exportedAt.addingTimeInterval(TimingPolicy.serializationTolerance),
                      !recovery.cleanExit else { throw invalid("运行检查点不一致。") }
            } else if recovery.segmentID != nil {
                throw invalid("暂停检查点仍引用运行片段。")
            }
            if let id = recovery.sessionID, !snapshot.sessions.contains(where: { $0.id == id }) { throw invalid("恢复记录不存在。") }
        } else if active.first?.status == .running { throw invalid("运行记录缺少检查点。") }
    }

    static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func validateArrival(_ arrival: ArrivalRecord, boundary: DayBoundary, now: Date) throws {
        guard arrival.day.isValid else { throw invalid("到达日期不存在。") }
        try validDate(arrival.arrivedAt)
        guard boundary.day(containing: arrival.arrivedAt) == arrival.day else {
            throw invalid("到达时刻不属于所标统计日。")
        }
        guard arrival.arrivedAt <= now.addingTimeInterval(TimingPolicy.serializationTolerance) else {
            throw invalid("到达时刻不能位于未来。")
        }
    }

    private static func validateReminders(_ snapshot: WorkspaceSnapshot, now: Date) throws {
        let preferences = snapshot.reminderPreferences
        guard ReminderPreferences.startReminderRange.contains(preferences.startReminderMinutes),
              ReminderPreferences.pauseReminderRange.contains(preferences.pauseReminderMinutes),
              ReminderPreferences.wrapUpLeadRange.contains(preferences.wrapUpLeadMinutes) else {
            throw invalid("提醒分钟数超出允许范围。")
        }
        guard ReminderPreferences.percentRange.contains(preferences.manualAttentionPercent),
              ReminderPreferences.percentRange.contains(preferences.manualCriticalPercent),
              preferences.manualAttentionPercent < preferences.manualCriticalPercent else {
            throw invalid("配速分界应满足 0 < 橙线 < 红线 ≤ 100%。")
        }
        for day in [snapshot.ritualState.lastRitualDay, snapshot.ritualState.lastCelebratedDay].compactMap({ $0 }) {
            guard day.isValid else { throw invalid("仪式账本的日期不存在。") }
        }
        let boundary = DayBoundary(snapshot)
        var previousDay: CalendarDay?
        for arrival in snapshot.arrivals {
            try validateArrival(arrival, boundary: boundary, now: now)
            if let previousDay, arrival.day <= previousDay {
                throw invalid("到达记录须按日期升序，每天最多一条。")
            }
            previousDay = arrival.day
        }
    }

    /// 系统时钟回拨时，旧数据仍以原始时间保存；新输入另行严格校验。
    static func evidenceDate(_ snapshot: WorkspaceSnapshot, now: Date) -> Date {
        // 每次提交都会调用：单遍扫描，不为全部片段分配临时数组。
        var latest = now
        for session in snapshot.sessions {
            for segment in session.segments { latest = max(latest, segment.startedAt, segment.endedAt ?? segment.startedAt) }
        }
        for arrival in snapshot.arrivals { latest = max(latest, arrival.arrivedAt) }
        return latest
    }

    private static func unique(_ ids: [UUID], _ label: String) throws {
        guard Set(ids).count == ids.count else { throw invalid("\(label) ID 重复。") }
    }

    private static func validDate(_ date: Date) throws {
        guard date.timeIntervalSince1970.isFinite else { throw invalid("时间值无效。") }
    }

    private static func invalid(_ message: String) -> FocusDeskError { .invalid(message) }
}
