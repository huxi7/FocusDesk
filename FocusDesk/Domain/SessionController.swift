/**
 * [INPUT]: 依赖 L10n、WorkspaceState、FocusClock 和时间不变量。
 * [OUTPUT]: 提供串行计时入口与共享的今日投入和目标计入量。
 * [POS]: 与计划共用 WorkspaceState 保存边界；运行中只推进检查点的确认时刻。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@Observable @MainActor
final class SessionController {
    let workspace: WorkspaceState
    var snapshot: WorkspaceSnapshot { workspace.snapshot }
    var errorMessage: String? {
        get { workspace.errorMessage }
        set { workspace.errorMessage = newValue }
    }
    var draftTitle = ""
    var draftCategoryID: UUID?
    var backupService: (any SnapshotBackup)? {
        get { workspace.backupService }
        set { workspace.backupService = newValue }
    }

    @ObservationIgnored let clock: any FocusClock
    @ObservationIgnored var lastReading: ClockReading?
    @ObservationIgnored let runID = UUID()

    var currentSession: SessionRecord? {
        if let last = snapshot.sessions.last, last.status != .ended { return last }
        return snapshot.sessions.first { $0.status != .ended }
    }
    var isRecovering: Bool { snapshot.recovery?.isPending == true }
    var now: Date {
        let reading = clock.read()
        if currentSession?.status == .running, clockChanged(reading) {
            return snapshot.recovery?.lastConfirmedAt ?? reading.wall
        }
        return reading.wall
    }

    init(store: any SessionStore, clock: any FocusClock = SystemFocusClock()) throws {
        workspace = try WorkspaceState(store: store)
        self.clock = clock
        let reading = clock.read()
        try SnapshotValidator.validate(snapshot, now: SnapshotValidator.evidenceDate(snapshot, now: reading.wall))
        if !isRecovering, currentSession?.status == .running {
            try establishRecovery(at: reading, reason: RecoveryRecord.unexpectedExit)
        }
        lastReading = reading
    }

    @discardableResult
    func perform(_ action: () throws -> Void) -> Bool {
        workspace.perform(action)
    }

    @discardableResult
    func performAsync(_ action: () async throws -> Void) async -> Bool {
        await workspace.performAsync(action)
    }

    func todayTotals(at now: Date) -> (today: TimeInterval, goal: TimeInterval) {
        workspace.focusTotals(at: now).totals(at: now)
    }

    func start(title: String, categoryID: UUID?) throws {
        try requireResolved()
        guard currentSession == nil else { throw FocusDeskError.alreadyActive }
        let reading = clock.read()
        var next = snapshot
        let session = try newSession(title: title, categoryID: categoryID, at: reading.wall)
        next.sessions.append(session)
        next.recovery = checkpoint(for: session, at: reading.wall)
        try commit(next, at: reading)
        draftTitle = ""
        draftCategoryID = nil
    }

    func pause() throws {
        try requireResolved()
        guard currentSession?.status == .running else { throw FocusDeskError.noActiveSession }
        let reading = try checkedReading()
        var next = snapshot
        let index = try activeIndex(in: next)
        closeOpen(in: &next.sessions[index], at: reading.wall)
        next.sessions[index].status = .paused
        next.sessions[index].updatedAt = reading.wall
        next.recovery = checkpoint(for: next.sessions[index], at: reading.wall)
        try commit(next, at: reading)
    }

    func resume() throws {
        try requireResolved()
        guard currentSession?.status == .paused else { throw FocusDeskError.noActiveSession }
        let reading = clock.read()
        var next = snapshot
        let index = try activeIndex(in: next)
        guard allRecordedEnds(in: next).allSatisfy({ $0 <= reading.wall }) else {
            throw FocusDeskError.invalid(L10n.text("系统时间早于已记录时间，请先核对系统时钟。", "The system clock is behind your saved records. Check the time on your Mac."))
        }
        next.sessions[index].segments.append(SegmentRecord(sessionID: next.sessions[index].id, startedAt: reading.wall))
        next.sessions[index].status = .running
        next.sessions[index].updatedAt = reading.wall
        next.recovery = checkpoint(for: next.sessions[index], at: reading.wall)
        try commit(next, at: reading)
    }

    func end() throws {
        try requireResolved()
        let reading = try checkedReading()
        var next = snapshot
        let index = try activeIndex(in: next)
        endSession(in: &next.sessions[index], at: reading.wall)
        next.recovery = nil
        try commit(next, at: reading)
    }

    func switchSession(title: String, categoryID: UUID?) throws {
        try requireResolved()
        let reading = try checkedReading()
        var next = snapshot
        let index = try activeIndex(in: next)
        let new = try newSession(title: title, categoryID: categoryID, at: reading.wall)
        endSession(in: &next.sessions[index], at: reading.wall)
        next.sessions.append(new)
        next.recovery = checkpoint(for: new, at: reading.wall)
        try commit(next, at: reading)
    }

    func checkpoint() throws {
        guard currentSession?.status == .running, !isRecovering else { return }
        let reading = try checkedReading()
        try workspace.advanceTimer(to: reading.wall, runID: runID)
        lastReading = reading
    }

    func prepareToQuit() throws {
        if currentSession?.status == .running { try pause() }
        var next = snapshot
        if var recovery = next.recovery {
            recovery.cleanExit = true
            next.recovery = recovery
        }
        try commit(next, at: clock.read())
    }

    func resolveRecovery(ranges: [TimeRange]) throws {
        guard isRecovering, let recovery = snapshot.recovery,
              let start = recovery.pendingStart, let end = recovery.pendingEnd else { return }
        let reading = clock.read()
        var next = snapshot
        let index = try activeIndex(in: next)
        for range in ranges {
            guard range.start >= start, range.end <= end, range.start < range.end, range.end <= reading.wall else {
                throw FocusDeskError.invalid(L10n.text("修正片段必须位于待确认区间内，且不能在未来。", "Adjusted intervals must fall within the time under review and end by now."))
            }
            next.sessions[index].segments.append(SegmentRecord(sessionID: next.sessions[index].id,
                startedAt: range.start, endedAt: range.end, source: .manual, isEdited: true))
        }
        next.sessions[index].segments.sort { $0.startedAt < $1.startedAt }
        next.sessions[index].isEdited = true
        next.sessions[index].updatedAt = reading.wall
        next.recovery = checkpoint(for: next.sessions[index], at: reading.wall)
        try commit(next, at: reading)
    }

    // MARK: - 保存边界

    func commit(_ candidate: WorkspaceSnapshot, at reading: ClockReading, kind: CommitKind = .change) throws {
        try workspace.commit(candidate, at: reading.wall, kind: kind)
        lastReading = reading
    }

    func requireResolved() throws {
        if isRecovering { throw FocusDeskError.recoveryRequired }
    }

    func activeIndex(in value: WorkspaceSnapshot) throws -> Int {
        guard let index = value.sessions.firstIndex(where: { $0.status != .ended }) else { throw FocusDeskError.noActiveSession }
        return index
    }

    func checkpoint(for session: SessionRecord, at date: Date) -> RecoveryRecord {
        RecoveryRecord(sessionID: session.id,
            segmentID: session.segments.first(where: { $0.endedAt == nil })?.id,
            lastConfirmedAt: date, cleanExit: false, runID: runID)
    }

    func checkedReading() throws -> ClockReading {
        let reading = clock.read()
        if currentSession?.status == .running, clockChanged(reading) {
            try establishRecovery(at: reading, reason: RecoveryRecord.clockChange)
            throw FocusDeskError.recoveryRequired
        }
        return reading
    }

    private func clockChanged(_ reading: ClockReading) -> Bool {
        guard let lastReading else { return false }
        let wallDelta = reading.wall.timeIntervalSince(lastReading.wall)
        let continuousDelta = reading.continuous - lastReading.continuous
        return abs(wallDelta - continuousDelta) > TimingPolicy.clockJumpTolerance
    }

    private func establishRecovery(at reading: ClockReading, reason: String) throws {
        var next = snapshot
        let index = try activeIndex(in: next)
        guard let open = next.sessions[index].segments.first(where: { $0.endedAt == nil }) else {
            throw FocusDeskError.invalid(L10n.text("无法定位未结束片段，原始数据已保留。", "Couldn’t find the open interval. Your data is intact."))
        }
        let confirmed = max(open.startedAt, next.recovery?.lastConfirmedAt ?? open.startedAt)
        closeOpen(in: &next.sessions[index], at: confirmed)
        next.sessions[index].status = .paused
        next.sessions[index].updatedAt = reading.wall
        next.recovery = RecoveryRecord(sessionID: next.sessions[index].id, segmentID: nil,
            lastConfirmedAt: confirmed, cleanExit: false, runID: runID,
            pendingStart: confirmed, pendingEnd: max(confirmed, reading.wall), reason: reason)
        // 时钟回拨不能删除已确认的时间，校验边界保留这份证据。
        try SnapshotValidator.validate(next, now: SnapshotValidator.evidenceDate(next, now: reading.wall))
        next.exportedAt = reading.wall
        try workspace.commit(next, at: reading.wall)
        lastReading = reading
    }

    private func newSession(title: String, categoryID: UUID?, at date: Date) throws -> SessionRecord {
        let title = try validateTitle(title)
        try validateCategory(categoryID)
        guard allRecordedEnds(in: snapshot).allSatisfy({ $0 <= date }) else {
            throw FocusDeskError.invalid(L10n.text("系统时间早于已记录时间，请先核对系统时钟。", "The system clock is behind your saved records. Check the time on your Mac."))
        }
        var session = SessionRecord(title: title, categoryID: categoryID, status: .running,
            createdAt: date, updatedAt: date)
        session.segments = [SegmentRecord(sessionID: session.id, startedAt: date)]
        return session
    }

    private func closeOpen(in session: inout SessionRecord, at date: Date) {
        guard let index = session.segments.firstIndex(where: { $0.endedAt == nil }) else { return }
        if session.segments[index].startedAt >= date { session.segments.remove(at: index) }
        else { session.segments[index].endedAt = date }
    }

    private func endSession(in session: inout SessionRecord, at date: Date) {
        closeOpen(in: &session, at: date)
        session.status = .ended
        session.endedAt = max(date, session.segments.compactMap(\.endedAt).max() ?? date)
        session.updatedAt = date
    }

    func validateTitle(_ title: String) throws -> String {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw FocusDeskError.invalid(L10n.text("请输入具体事项。", "Enter a task name.")) }
        return cleaned
    }

    func validateCategory(_ id: UUID?) throws {
        if let id, !snapshot.categories.contains(where: { $0.id == id }) {
            throw FocusDeskError.invalid(L10n.text("所选分类不存在。", "The selected category doesn’t exist."))
        }
    }

    private func allRecordedEnds(in value: WorkspaceSnapshot) -> [Date] {
        value.sessions.flatMap(\.segments).compactMap(\.endedAt)
    }
}
