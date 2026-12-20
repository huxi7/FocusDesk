/**
 * [INPUT]: 依赖 ReminderLedger 的持久值、ReminderPresence 的已确认区间、共享日汇总与工作区日界。
 * [OUTPUT]: 恢复时按统计日归并账本，求值时仅更新当前日。登记首启到达，重置失真的在场基线。
 * [POS]: 提醒状态机的检查点边界。仅转换值类型；父协调器经 WorkspaceState 提交后交付副作用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

extension ReminderEngine {
    /// 在第一次求值前调用。应用关闭期间不推断在场，恢复后从 now 继续累计。
    mutating func restoreLedger(_ ledger: [ReminderDayLedger], snapshot: WorkspaceSnapshot, now: Date, focus: DayFocusTotals? = nil) {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return }
        let boundary = DayBoundary(snapshot)
        let today = boundary.day(containing: now)
        if ledger.indices.dropFirst().allSatisfy({ ledger[$0 - 1].day < ledger[$0].day }) {
            ledgerHistory = ledger
        } else {
            let byDay = Dictionary(ledger.lazy.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
            ledgerHistory = byDay.values.sorted { $0.day < $1.day }
        }
        days = [:]
        for entry in ledgerHistory {
            days[boundary.start(of: entry.day)] = DayState(
                statistics: ReminderStatistics(executedRounds: entry.executedRounds, ignoredRounds: entry.ignoredRounds),
                startDismissed: entry.startDismissed, hasFocused: entry.hasFocused,
                wrapUpAttempted: entry.wrapUpAttempted)
        }
        let dayStart = boundary.start(of: today)
        currentDay = dayStart
        if days[dayStart] == nil { days[dayStart] = DayState() }
        statisticalDay = today
        configuration = Configuration(snapshot)
        lastEvaluatedAt = now
        startBaseline = now
        facts = ReminderDayFacts(snapshot: snapshot, now: now, focus: focus)
        cachedSessions = snapshot.sessions
        cachedHiddenRecents = snapshot.hiddenRecentSessionIDs
        cachedCategories = snapshot.dailyGoal?.categoryIDs
        let entry = ledgerHistory.last { $0.day == today }
        round = entry?.activeRound.flatMap { restoreRound($0, now: now) }
        wrapUp = entry?.wrapUpRound.flatMap { restoreRound($0, now: now) }
        suppressedPause = entry?.ignoredPause.map { .pause($0.sessionID, $0.pausedAt) }
        snooze = nil
        if let entry, let seconds = entry.snoozedPresenceSeconds {
            let context = entry.snoozedPause.map { Context.pause($0.sessionID, $0.pausedAt) }
                ?? snapshot.firstArrival(since: dayStart, through: now).map { Context.start($0.arrivedAt) }
            if let context { snooze = Snooze(context: context, began: now, confirmedSeconds: seconds) }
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
        guard (allowExistingLedger || !ledgerHistory.contains { $0.day == day }), emittedArrivals[day] == nil,
              !snapshot.hasArrival(in: boundary.interval(of: day)),
              (allowExistingLedger || !ReminderDayFacts(snapshot: snapshot, now: now).hasConfirmedWork) else { return }
        presence.arrivals.append(now)
    }

    mutating func exportLedger() -> [ReminderDayLedger] {
        archiveCurrentLedger(endingDay: false)
        return ledgerHistory
    }

    mutating func archiveCurrentLedger(endingDay: Bool) {
        guard let currentDay, let statisticalDay, let state = days[currentDay] else { return }
        let index = ledgerHistory.lastIndex { $0.day == statisticalDay }
        var entry = index.map { ledgerHistory[$0] } ?? ReminderDayLedger(day: statisticalDay)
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
        entry.snoozedPresenceSeconds = !endingDay ? snooze.map {
            $0.confirmedSeconds + presence.elapsed(since: $0.began)
        } : nil
        if !endingDay, case .pause(let id, let date) = snooze?.context {
            entry.snoozedPause = ReminderPauseIdentity(sessionID: id, pausedAt: date)
        } else { entry.snoozedPause = nil }
        if let paceKey, paceKey.day == statisticalDay {
            entry.automaticPace = ReminderPaceLedger(timeZoneIdentifier: paceKey.timeZone,
                dayStartHour: paceKey.startHour, endOfDayMinutes: paceKey.endMinutes, categoryIDs: paceKey.categories,
                attention: cachedAutomaticThresholds.attention, critical: cachedAutomaticThresholds.critical,
                isFallback: cachedAutomaticThresholds.isFallback)
        }
        if let index {
            guard ledgerHistory[index] != entry else { return }
            ledgerHistory[index] = entry
        } else {
            // 新日通常追加到末尾。时钟回拨或日界前移时也能插入历史中间。
            let insertion = ledgerHistory.firstIndex { $0.day > statisticalDay } ?? ledgerHistory.endIndex
            ledgerHistory.insert(entry, at: insertion)
        }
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
        if var snooze {
            snooze.confirmedSeconds += presence.elapsed(since: snooze.began)
            snooze.began = event.date
            self.snooze = snooze
        }
        presence = ReminderPresence(now: event.date, current: event)
        lastEvaluatedAt = event.date
    }

    private func checkpoint(_ active: Round) -> ReminderRoundLedger {
        ReminderRoundLedger(id: active.id, kind: active.context.kind, sessionID: active.context.sessionID,
            contextAt: active.context.date, level: active.isReady ? .panel : nil,
            confirmedPresenceSeconds: active.restoredPresenceSeconds + presence.elapsed(since: active.began),
            promotedPresenceSeconds: nil, isImmediate: false,
            notificationAttempted: false, panelAttempted: active.isReady)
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
        // 旧账本的已确认在场时间照常续算。已到浮窗或已完成稍后的轮次直接恢复。
        return Round(id: saved.id, context: context, began: now,
            isReady: saved.level == .panel || saved.isImmediate || saved.kind == .wrapUp,
            restoredPresenceSeconds: saved.confirmedPresenceSeconds)
    }
}
