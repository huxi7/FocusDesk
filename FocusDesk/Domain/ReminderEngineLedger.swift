/**
 * [INPUT]: 依赖 ReminderLedger 的持久值、ReminderPresence 的已确认区间与工作区日界。
 * [OUTPUT]: 扩展 ReminderEngine，恢复与导出每日账本；凭启动资格登记首启到达，重置失真的在场基线。
 * [POS]: 提醒状态机的检查点边界。仅转换值类型；父协调器经 WorkspaceState 提交后交付副作用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

extension ReminderEngine {
    /// 在第一次求值前调用。应用关闭期间不推断在场，恢复后从 now 继续累计。
    mutating func restoreLedger(_ ledger: [ReminderDayLedger], snapshot: WorkspaceSnapshot, now: Date) {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return }
        let boundary = DayBoundary(snapshot)
        let today = boundary.day(containing: now)
        ledgerHistory = [:]
        days = [:]
        for entry in ledger {
            ledgerHistory[entry.day] = entry
            days[boundary.start(of: entry.day)] = DayState(
                statistics: ReminderStatistics(notificationCount: Set(entry.notificationIDs).count,
                    panelCount: Set(entry.panelIDs).count, executedRounds: entry.executedRounds,
                    ignoredRounds: entry.ignoredRounds),
                notificationIDs: Set(entry.notificationIDs), panelIDs: Set(entry.panelIDs),
                startDismissed: entry.startDismissed, hasFocused: entry.hasFocused,
                wrapUpAttempted: entry.wrapUpAttempted)
        }
        currentDay = boundary.start(of: today)
        if let currentDay, days[currentDay] == nil { days[currentDay] = DayState() }
        statisticalDay = today
        configuration = Configuration(snapshot)
        lastEvaluatedAt = now
        startBaseline = now
        facts = ReminderDayFacts(snapshot: snapshot, now: now)
        cachedSessions = snapshot.sessions
        cachedCategories = snapshot.dailyGoal?.categoryIDs
        restoredNotificationIDs = []
        restoredPanelIDs = []
        let entry = ledgerHistory[today]
        round = entry?.activeRound.flatMap { restoreRound($0, now: now) }
        wrapUp = entry?.wrapUpRound.flatMap { restoreRound($0, now: now) }
        suppressedPause = entry?.ignoredPause.map { .pause($0.sessionID, $0.pausedAt) }
        restoredSnoozeSeconds = entry?.snoozedPresenceSeconds ?? 0
        snoozedAt = entry?.snoozedPresenceSeconds == nil ? nil : now
        for active in [round, wrapUp].compactMap({ $0 }) {
            if entry?.notificationIDs.contains(active.id) == true { restoredNotificationIDs.insert(active.id) }
            if entry?.panelIDs.contains(active.id) == true { restoredPanelIDs.insert(active.id) }
        }
        if let saved = entry?.automaticPace,
           saved.timeZoneIdentifier == snapshot.timeZoneIdentifier,
           saved.dayStartHour == snapshot.dayStartHour,
           saved.endOfDayMinutes == snapshot.endOfDayMinutes,
           saved.categoryIDs == snapshot.dailyGoal?.categoryIDs {
            paceKey = PaceKey(day: today, timeZone: saved.timeZoneIdentifier, startHour: saved.dayStartHour,
                              endMinutes: saved.endOfDayMinutes, categories: saved.categoryIDs)
            cachedAutomaticThresholds = PaceThresholds(attention: saved.attention, critical: saved.critical,
                                                       isFallback: saved.isFallback)
        } else { paceKey = nil }
    }

    /// 默认拒绝已有账本或专注事实。父协调器固定启动资格后，允许升级当天已有工作及启动后生成空账本。
    /// 已有到达始终拒绝重复登记。
    mutating func registerInitialArrival(snapshot: WorkspaceSnapshot, now: Date, allowExistingLedger: Bool = false) {
        guard now.timeIntervalSinceReferenceDate.isFinite, presence.state == .present else { return }
        let boundary = DayBoundary(snapshot)
        let day = boundary.day(containing: now)
        guard (allowExistingLedger || ledgerHistory[day] == nil), emittedArrivals[day] == nil,
              !snapshot.arrivals.contains(where: { boundary.day(containing: $0.arrivedAt) == day }),
              (allowExistingLedger || !ReminderDayFacts(snapshot: snapshot, now: now).hasConfirmedWork) else { return }
        presence.arrivals.append(now)
    }

    mutating func exportLedger() -> [ReminderDayLedger] {
        archiveCurrentLedger(endingDay: false)
        return ledgerHistory.values.sorted { $0.day < $1.day }
    }

    mutating func archiveCurrentLedger(endingDay: Bool) {
        guard let currentDay, let statisticalDay, let state = days[currentDay] else { return }
        var entry = ledgerHistory[statisticalDay] ?? ReminderDayLedger(day: statisticalDay)
        entry.notificationIDs = state.notificationIDs.sorted { $0.uuidString < $1.uuidString }
        entry.panelIDs = state.panelIDs.sorted { $0.uuidString < $1.uuidString }
        entry.executedRounds = state.statistics.executedRounds
        entry.ignoredRounds = state.statistics.ignoredRounds
        entry.startDismissed = state.startDismissed
        entry.hasFocused = state.hasFocused
        entry.wrapUpAttempted = state.wrapUpAttempted
        entry.activeRound = endingDay ? nil : round.map(checkpoint)
        entry.wrapUpRound = endingDay ? nil : wrapUp.map(checkpoint)
        if !endingDay, case .pause(let id, let date) = suppressedPause {
            entry.ignoredPause = ReminderPauseIdentity(sessionID: id, pausedAt: date)
        } else { entry.ignoredPause = nil }
        entry.snoozedPresenceSeconds = !endingDay ? snoozedAt.map {
            restoredSnoozeSeconds + presence.elapsed(since: $0)
        } : nil
        if let paceKey, paceKey.day == statisticalDay {
            entry.automaticPace = ReminderPaceLedger(timeZoneIdentifier: paceKey.timeZone,
                dayStartHour: paceKey.startHour, endOfDayMinutes: paceKey.endMinutes, categoryIDs: paceKey.categories,
                attention: cachedAutomaticThresholds.attention, critical: cachedAutomaticThresholds.critical,
                isFallback: cachedAutomaticThresholds.isFallback)
        }
        ledgerHistory[statisticalDay] = entry
    }

    /// 时钟或读数失真时保留已确认秒数，清除旧离场起点与未知区间。
    mutating func resetPresenceHistory(at event: PresenceEvent) {
        guard event.date.timeIntervalSinceReferenceDate.isFinite else { return }
        if var active = round {
            active.restoredPresenceSeconds += presence.elapsed(since: active.began)
            active.began = event.date
            round = active
        }
        if var active = wrapUp {
            active.restoredPresenceSeconds += presence.elapsed(since: active.began)
            active.began = event.date
            wrapUp = active
        }
        if let snoozedAt {
            restoredSnoozeSeconds += presence.elapsed(since: snoozedAt)
            self.snoozedAt = event.date
        }
        presence = ReminderPresence(now: event.date, current: event)
        lastEvaluatedAt = event.date
    }

    private func checkpoint(_ active: Round) -> ReminderRoundLedger {
        ReminderRoundLedger(id: active.id, kind: active.context.kind, sessionID: active.context.sessionID,
            contextAt: active.context.date, level: active.level,
            confirmedPresenceSeconds: active.restoredPresenceSeconds + presence.elapsed(since: active.began),
            promotedPresenceSeconds: active.promotedPresence, isImmediate: active.immediate,
            notificationAttempted: active.notificationAttempted, panelAttempted: active.panelAttempted)
    }

    private func restoreRound(_ saved: ReminderRoundLedger, now: Date) -> Round? {
        let context: Context
        switch saved.kind {
        case .start: context = .start(saved.contextAt)
        case .pause:
            guard let id = saved.sessionID else { return nil }
            context = .pause(id, saved.contextAt)
        case .wrapUp: context = .wrapUp(saved.contextAt)
        }
        // 重建三级窗口不再次扣额度；通知保留投递标记，不再发声。
        return Round(id: saved.id, context: context, began: now, immediate: saved.isImmediate,
            level: saved.level, notificationAttempted: saved.notificationAttempted, panelAttempted: false,
            usedReturn: saved.kind == .pause && (saved.level?.rawValue ?? 0) >= ReminderLevel.notification.rawValue,
            promotedPresence: saved.promotedPresenceSeconds, restoredPresenceSeconds: saved.confirmedPresenceSeconds)
    }
}
