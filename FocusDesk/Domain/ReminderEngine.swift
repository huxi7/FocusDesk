/**
 * [INPUT]: 依赖工作区快照、注入时间、PresenceEvent 与 ReminderPace 的历史分界。
 * [OUTPUT]: 提供 ReminderEngine、ReminderOutput 与 ReminderStatistics。输出呈现、送达、撤回与到达提交意图。
 * [POS]: 提醒的纯值状态机。外壳执行副作用，WorkspaceState 提交记录；引擎从新快照确认业务动作。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct ReminderOutput: Equatable, Sendable {
    var presentation: MenuBarPresentation
    var notifications: [ReminderPrompt] = []
    /// 仅在显示或内容变化时返回；nil 表示保持当前浮窗。
    var panel: ReminderPrompt?
    /// 同一 ID 同时撤回通知与提醒浮窗，不关闭普通计时窗口。
    var withdrawIDs: [UUID] = []
    /// 每个到达只输出一次；调用方负责可靠提交与失败重试。
    var arrivals: [ArrivalRecord] = []
    /// 完整账本快照。调用方保存成功后再交付本次系统副作用。
    var ledger: [ReminderDayLedger] = []
}

struct ReminderStatistics: Equatable, Sendable {
    var notificationCount = 0
    var panelCount = 0
    var executedRounds = 0
    var ignoredRounds = 0
}

struct ReminderEngine: Sendable {
    static let dailyNotificationLimit = 8
    static let dailyPanelLimit = 3
    static let snoozePresenceSeconds: TimeInterval = 30 * 60

    private(set) var paceThresholds = PaceThresholds.fallback
    private(set) var automaticThresholdCalculationCount = 0
    var statistics: ReminderStatistics { currentDay.flatMap { days[$0]?.statistics } ?? ReminderStatistics() }

    var presence: ReminderPresence
    private let launchedAt: Date
    var currentDay: Date?
    var statisticalDay: CalendarDay?
    var configuration: Configuration?
    var lastEvaluatedAt: Date?
    var days: [Date: DayState] = [:]
    var emittedArrivals: [CalendarDay: ArrivalRecord] = [:]
    var round: Round?
    var wrapUp: Round?
    private var delivered: [UUID: ReminderPrompt] = [:]
    private var shownPanel: ReminderPrompt?
    private var pendingActions: [UUID: ReminderAction] = [:]
    var pendingWithdrawals: Set<UUID> = []
    var ledgerHistory: [CalendarDay: ReminderDayLedger] = [:]
    var restoredSnoozeSeconds: TimeInterval = 0
    var restoredNotificationIDs: Set<UUID> = []
    var restoredPanelIDs: Set<UUID> = []
    var suppressedPause: Context?
    var snoozedAt: Date?
    var startBaseline: Date?
    var cachedSessions: [SessionRecord]?
    var cachedCategories: [UUID]?
    var facts: ReminderDayFacts?
    var paceKey: PaceKey?
    var cachedAutomaticThresholds = PaceThresholds.fallback
    private var paceEvaluatedMinute: Double?
    private var menuPaceSeverity = ReminderSeverity.normal
    private var lastPresentation = MenuBarPresentation(text: "FocusDesk", severity: .normal,
                                                      style: .coloredText, accessibilityText: "FocusDesk")

    /// 初始在场必须由来源显式注入；默认未知按离开对待，不推断过去的在场时间。
    init(now: Date, presence: PresenceState = .away) {
        launchedAt = now
        self.presence = ReminderPresence(now: now, current: PresenceEvent(date: now, state: presence))
    }

    /// 系统侧注入已知的离场起点；初始在场不证明此前有三小时离场。
    init(now: Date, current: PresenceEvent) {
        launchedAt = now
        presence = ReminderPresence(now: now, current: current)
    }

    mutating func receive(_ event: PresenceEvent) {
        if event.resetsHistory { resetPresenceHistory(at: event) }
        else { presence.receive(event) }
    }

    /// 普通计时提交不改变当日分界；导入或历史修正后由调用方显式失效。
    mutating func invalidateAutomaticThresholds() { paceKey = nil }

    mutating func evaluate(snapshot: WorkspaceSnapshot, now: Date,
                           notificationsAvailable: Bool) -> ReminderOutput {
        guard now.timeIntervalSinceReferenceDate.isFinite else {
            return ReminderOutput(presentation: lastPresentation, ledger: exportLedger())
        }
        let boundary = DayBoundary(snapshot)
        let day = boundary.day(containing: now)
        let dayStart = boundary.start(of: day)
        let nextConfiguration = Configuration(snapshot)
        let boundaryChanged = configuration.map {
            $0.timeZone != nextConfiguration.timeZone || $0.startHour != nextConfiguration.startHour
        } ?? false
        if let configuration, configuration != nextConfiguration {
            paceEvaluatedMinute = nil
            if let round { withdrawNotification(round.id) }
            if configuration.wrapUpChanged(from: nextConfiguration) {
                retireWrapUp()
                if let currentDay { days[currentDay]?.wrapUpAttempted = false }
            }
        }
        configuration = nextConfiguration
        if let lastEvaluatedAt, now < lastEvaluatedAt {
            retireRound()
            retireWrapUp()
            startBaseline = now
        }
        lastEvaluatedAt = now
        presence.advance(to: now)
        if currentDay != dayStart || boundaryChanged {
            archiveCurrentLedger(endingDay: true)
            let sameStatisticalDay = statisticalDay == day
            let retainedPause = boundaryChanged && sameStatisticalDay ? suppressedPause : nil
            let carriedState = boundaryChanged ? currentDay.flatMap { days[$0] } : nil
            retireRound()
            retireWrapUp()
            currentDay = dayStart
            statisticalDay = day
            var dayState = days[dayStart] ?? DayState()
            if let carriedState {
                dayState.notificationIDs.formUnion(carriedState.notificationIDs)
                dayState.panelIDs.formUnion(carriedState.panelIDs)
                dayState.notificationIDs = Set(dayState.notificationIDs.sorted { $0.uuidString < $1.uuidString }
                    .prefix(Self.dailyNotificationLimit))
                dayState.panelIDs = Set(dayState.panelIDs.sorted { $0.uuidString < $1.uuidString }
                    .prefix(Self.dailyPanelLimit))
                dayState.statistics.notificationCount = dayState.notificationIDs.count
                dayState.statistics.panelCount = dayState.panelIDs.count
                dayState.statistics.executedRounds = max(dayState.statistics.executedRounds, carriedState.statistics.executedRounds)
                dayState.statistics.ignoredRounds = max(dayState.statistics.ignoredRounds, carriedState.statistics.ignoredRounds)
                if sameStatisticalDay {
                    dayState.startDismissed = dayState.startDismissed || carriedState.startDismissed
                    dayState.hasFocused = dayState.hasFocused || carriedState.hasFocused
                }
            }
            days[dayStart] = dayState
            suppressedPause = retainedPause
            snoozedAt = nil
            restoredSnoozeSeconds = 0
            startBaseline = now
            facts = nil
            presence.discard(before: dayStart)
            emittedArrivals = Dictionary(grouping: emittedArrivals.values, by: {
                boundary.day(containing: $0.arrivedAt)
            }).mapValues { records in
                let first = records.min { $0.arrivedAt < $1.arrivedAt }!
                return ArrivalRecord(day: boundary.day(containing: first.arrivedAt), arrivedAt: first.arrivedAt)
            }
        }
        var output = ReminderOutput(presentation: lastPresentation)
        confirmArrivals(snapshot: snapshot, boundary: boundary, now: now, output: &output)
        let arrival = snapshot.arrivals.filter {
            $0.arrivedAt.timeIntervalSinceReferenceDate.isFinite && $0.arrivedAt <= now
                && boundary.day(containing: $0.arrivedAt) == day
        }.min { $0.arrivedAt < $1.arrivedAt } ?? emittedArrivals[day]
        refreshFacts(snapshot: snapshot, now: now)
        refreshPace(snapshot: snapshot, now: now, day: day)
        guard let facts else { return output }
        let totals = facts.totals(at: now)
        if facts.hasConfirmedWork { days[dayStart]?.hasFocused = true }
        let preferences = snapshot.reminderPreferences
        let validCutoff = (0..<1440).contains(snapshot.endOfDayMinutes)
            && snapshot.endOfDayMinutes != boundary.startHour * 60
        let cutoff = validCutoff ? boundary.endOfDay(day, minutes: snapshot.endOfDayMinutes) : dayStart
        let minute = floor(now.timeIntervalSinceReferenceDate / 60)
        if paceEvaluatedMinute != minute {
            menuPaceSeverity = ReminderPresentation.pace(goal: snapshot.dailyGoal, contribution: totals.goal,
                remainingTime: cutoff.timeIntervalSince(now), thresholds: paceThresholds)
            paceEvaluatedMinute = minute
        }
        let wrapUpBegins = cutoff.addingTimeInterval(-TimeInterval(max(0, preferences.wrapUpLeadMinutes)) * 60)
        let wrapUpWindow = preferences.wrapUpEnabled && now >= wrapUpBegins
        let allowed = now < cutoff && arrival != nil && !wrapUpWindow && snapshot.recovery?.isPending != true

        var context: Context?
        if allowed, let session = facts.active, session.status == .paused, preferences.pauseReminderEnabled {
            context = .pause(session.id, ReminderDayFacts.pauseStart(session))
        } else if allowed, facts.active == nil, totals.today == 0, days[dayStart]?.hasFocused != true,
                  preferences.startReminderEnabled,
                  let arrival, arrival.arrivedAt <= now, days[dayStart]?.startDismissed != true {
            context = .start(arrival.arrivedAt)
        }
        if context != round?.context { retireRound(confirming: snapshot) }
        if context != suppressedPause { suppressedPause = nil }
        if context == nil {
            snoozedAt = nil
            restoredSnoozeSeconds = 0
            startBaseline = now
        }
        var snoozeReady = false
        if let snoozedAt {
            snoozeReady = restoredSnoozeSeconds + presence.elapsed(since: snoozedAt) >= Self.snoozePresenceSeconds
            if snoozeReady {
                self.snoozedAt = nil
                restoredSnoozeSeconds = 0
            }
        }
        if round == nil, let context, context != suppressedPause, snoozedAt == nil {
            let began = max(context.date, max(launchedAt, startBaseline ?? dayStart))
            round = Round(context: context, began: snoozeReady ? now : began, immediate: snoozeReady)
        }
        if var active = round {
            advanceRound(&active, preferences: preferences, now: now)
            if let level = active.level {
                let prompt = makePrompt(round: active, level: level, snapshot: snapshot, facts: facts,
                                        arrival: arrival, now: now, cutoff: cutoff, boundary: boundary)
                emit(&active, prompt: prompt, notificationsAvailable: notificationsAvailable, output: &output)
            } else { withdraw(active.id) }
            round = active
        }
        presence.returns.removeAll()
        let wrapUpAllowed = validCutoff && now <= cutoff && arrival != nil && wrapUpWindow
            && snapshot.recovery?.isPending != true
        if !wrapUpAllowed {
            retireWrapUp()
        } else {
            if presence.state == .present, wrapUp == nil, days[dayStart]?.wrapUpAttempted != true {
                days[dayStart]?.wrapUpAttempted = true
                wrapUp = Round(context: .wrapUp(wrapUpBegins), began: now, immediate: true)
            }
            if var active = wrapUp {
                advanceRound(&active, preferences: preferences, now: now)
                if let level = active.level {
                    let prompt = makeWrapUp(snapshot: snapshot, facts: facts, now: now, cutoff: cutoff,
                                            boundary: boundary, level: level, id: active.id)
                    emit(&active, prompt: prompt, notificationsAvailable: notificationsAvailable, output: &output)
                }
                wrapUp = active
            }
        }
        let reminderSeverity: ReminderSeverity = round?.level == nil && wrapUp?.level == nil ? .normal : .attention
        let reminderHint: String?
        if wrapUp?.level != nil { reminderHint = "临近收工" }
        else if round?.level != nil {
            reminderHint = round?.context.kind == .pause ? "暂停已有一段时间 · 可以继续专注" : "来到电脑前还未开始专注"
        } else { reminderHint = nil }
        output.presentation = ReminderPresentation.menu(snapshot: snapshot, facts: facts, now: now,
                                                         cutoff: cutoff, thresholds: paceThresholds,
                                                         reminderSeverity: reminderSeverity,
                                                         cachedPaceSeverity: menuPaceSeverity, reminderHint: reminderHint)
        lastPresentation = output.presentation
        output.ledger = exportLedger()
        output.withdrawIDs = pendingWithdrawals.sorted { $0.uuidString < $1.uuidString }
        pendingWithdrawals.removeAll()
        return output
    }

    /// 业务动作只登记意图；只有后续快照改变计时状态，才结束回合并计为已执行。
    /// dismiss/snooze 是本地动作。收工提醒只陈述事实，唯一动作是关闭。
    mutating func handle(action: ReminderAction, for id: UUID, now: Date) {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return }
        presence.advance(to: now)
        if let active = round, active.id == id {
            switch action {
            case .dismiss:
                countIgnored()
                if active.context.kind == .start, let currentDay { days[currentDay]?.startDismissed = true }
                if active.context.kind == .pause { suppressedPause = active.context }
                retireRound()
            case .snooze where active.context.kind == .start:
                countExecuted()
                retireRound()
                snoozedAt = now
                restoredSnoozeSeconds = 0
            case .resume where active.context.kind == .pause,
                 .end where active.context.kind == .pause:
                pendingActions[id] = action
            case .start(let title) where active.context.kind == .start:
                if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pendingActions[id] = action }
            default: break
            }
        } else if wrapUp?.id == id {
            if action == .dismiss {
                countIgnored()
                retireWrapUp()
            }
        }
    }

    /// 外壳报告投递失败后，同一 ID 重试；限额不重复扣减。
    mutating func deliveryFailed(for id: UUID, level: ReminderLevel) {
        guard round?.id == id || wrapUp?.id == id else { return }
        if level == .notification {
            delivered.removeValue(forKey: id)
            if round?.id == id { round?.notificationAttempted = false }
            if wrapUp?.id == id { wrapUp?.notificationAttempted = false }
        } else if level == .panel {
            if shownPanel?.id == id { shownPanel = nil }
            if round?.id == id { round?.panelAttempted = false }
            if wrapUp?.id == id { wrapUp?.panelAttempted = false }
        }
    }

    // MARK: - 日内事实与历史缓存

    private mutating func confirmArrivals(snapshot: WorkspaceSnapshot, boundary: DayBoundary, now: Date,
                                         output: inout ReminderOutput) {
        for date in presence.arrivals where date <= now {
            let day = boundary.day(containing: date)
            guard !snapshot.arrivals.contains(where: {
                $0.arrivedAt.timeIntervalSinceReferenceDate.isFinite
                    && boundary.day(containing: $0.arrivedAt) == day
            }), emittedArrivals[day] == nil else { continue }
            let arrival = ArrivalRecord(day: day, arrivedAt: date)
            emittedArrivals[day] = arrival
            output.arrivals.append(arrival)
        }
        presence.arrivals.removeAll { $0 <= now }
    }

    private mutating func refreshFacts(snapshot: WorkspaceSnapshot, now: Date) {
        let categories = snapshot.dailyGoal?.categoryIDs
        guard facts == nil || cachedSessions != snapshot.sessions || cachedCategories != categories else { return }
        if cachedSessions != nil, let round { withdrawNotification(round.id) }
        if let cachedSessions, Set(cachedSessions.map(\.id)) != Set(snapshot.sessions.map(\.id)) {
            retireRound(confirming: snapshot)
            startBaseline = now
        } else if let round, case .pause(let id, let pausedAt) = round.context,
                  !snapshot.sessions.contains(where: {
                      $0.id == id && $0.status == .paused && ReminderDayFacts.pauseStart($0) == pausedAt
                  }) {
            retireRound(confirming: snapshot)
        }
        cachedSessions = snapshot.sessions
        cachedCategories = categories
        facts = ReminderDayFacts(snapshot: snapshot, now: now)
        paceEvaluatedMinute = nil
    }

    private mutating func refreshPace(snapshot: WorkspaceSnapshot, now: Date, day: CalendarDay) {
        let preferences = snapshot.reminderPreferences
        if preferences.paceMode == .manual {
            let attention = Double(min(100, max(1, preferences.manualAttentionPercent))) / 100
            let critical = Double(min(100, max(1, preferences.manualCriticalPercent))) / 100
            paceThresholds = PaceThresholds(attention: min(attention, critical), critical: max(attention, critical), isFallback: false)
            return
        }
        let key = PaceKey(day: day, timeZone: snapshot.timeZoneIdentifier, startHour: snapshot.dayStartHour,
                          endMinutes: snapshot.endOfDayMinutes, categories: snapshot.dailyGoal?.categoryIDs)
        if key != paceKey {
            cachedAutomaticThresholds = ReminderPace.automaticThresholds(snapshot: snapshot, now: now)
            paceKey = key
            automaticThresholdCalculationCount += 1
            paceEvaluatedMinute = nil
        }
        paceThresholds = cachedAutomaticThresholds
    }

    // MARK: - 回合推进

    private mutating func advanceRound(_ active: inout Round, preferences: ReminderPreferences, now: Date) {
        let threshold = TimeInterval(max(0, active.context.kind == .pause
            ? preferences.pauseReminderMinutes : preferences.startReminderMinutes)) * 60
        let escalation = TimeInterval(max(1, preferences.escalationMinutes)) * 60
        let elapsed = active.restoredPresenceSeconds + presence.elapsed(since: active.began)
        if let promoted = active.promotedPresence, promoted > elapsed { active.promotedPresence = elapsed }
        let first = active.immediate ? 0 : threshold
        if active.context.kind == .pause, !active.usedReturn, presence.state == .present,
           presence.returns.contains(where: { $0 >= active.context.date && $0 <= now }),
           now.timeIntervalSince(active.context.date) >= threshold {
            active.usedReturn = true
            if (active.level?.rawValue ?? 0) < ReminderLevel.notification.rawValue {
                active.level = .notification
                active.promotedPresence = elapsed
                active.lastAdvancedAt = now
                return
            }
        }
        // 回溯离场可撤销尚未送达的菜单栏级；浮窗停留到明确动作。
        if active.level == .menuBar, elapsed < first {
            active.level = nil
            active.promotedPresence = nil
        }
        guard presence.state == .present, active.lastAdvancedAt != now else { return }
        if active.level == nil, elapsed >= first {
            active.level = .menuBar
        } else if let level = active.level, level < .panel,
                  elapsed >= (active.promotedPresence ?? elapsed) + escalation {
            active.level = ReminderLevel(rawValue: level.rawValue + 1)
        } else { return }
        active.promotedPresence = elapsed
        active.lastAdvancedAt = now
    }

    private func makePrompt(round: Round, level: ReminderLevel, snapshot: WorkspaceSnapshot,
                            facts: ReminderDayFacts, arrival: ArrivalRecord?, now: Date, cutoff: Date,
                            boundary: DayBoundary) -> ReminderPrompt {
        let title: String
        let actions: [ReminderAction]
        var since = round.context.date
        if round.context.kind == .pause {
            let name = facts.active?.title ?? "当前事项"
            let elapsed = TimeMath.formatDuration(max(0, now.timeIntervalSince(round.context.date)))
            title = "「\(name)」已暂停\(elapsed)"
            actions = [.resume, .end]
        } else {
            let date = arrival?.arrivedAt ?? round.context.date
            since = date
            title = "\(ReminderPresentation.clock(date, boundary: boundary))到电脑前，已过\(TimeMath.formatDuration(max(0, now.timeIntervalSince(date))))"
            let suggestion = facts.latestTitle.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
            actions = suggestion.map { [.start(title: $0), .snooze] } ?? [.open, .snooze]
        }
        let stakes = makeStakes(snapshot: snapshot, facts: facts, now: now, cutoff: cutoff)
        return ReminderPrompt(id: round.id, kind: round.context.kind, level: level, title: title,
                              detail: "\(ReminderPresentation.clock(round.context.date, boundary: boundary))起 · 第\(level.rawValue)次提醒",
                              actions: actions, since: since, stakes: stakes.text, severity: stakes.severity)
    }

    /// 只陈述事实：目标或保底还差多少，距收工还有多久。
    /// 配速越过红线且保底未达时改报保底，与菜单栏的保底文案同一口径。
    private func makeStakes(snapshot: WorkspaceSnapshot, facts: ReminderDayFacts, now: Date,
                            cutoff: Date) -> (text: String?, severity: ReminderSeverity) {
        let measured = facts.totals(at: now).goal
        var parts: [String] = []
        var severity = ReminderSeverity.attention
        if let goal = snapshot.dailyGoal, goal.isEnabled, goal.targetSeconds.isFinite, goal.targetSeconds > measured {
            let floorRemaining = goal.floorSeconds.isFinite ? max(0, goal.floorSeconds - measured) : 0
            if snapshot.reminderPreferences.paceColorEnabled, menuPaceSeverity == .critical, floorRemaining > 0 {
                severity = .critical
                parts.append("保底还差" + TimeMath.formatDuration(floorRemaining))
            } else {
                parts.append("今日目标还差" + TimeMath.formatDuration(goal.targetSeconds - measured))
            }
        }
        if cutoff > now { parts.append("距收工" + TimeMath.formatDuration(cutoff.timeIntervalSince(now))) }
        return (parts.isEmpty ? nil : parts.joined(separator: " · "), severity)
    }

    private func makeWrapUp(snapshot: WorkspaceSnapshot, facts: ReminderDayFacts, now: Date, cutoff: Date,
                            boundary: DayBoundary, level: ReminderLevel, id: UUID) -> ReminderPrompt {
        let totals = facts.totals(at: now)
        var title = "今日专注" + TimeMath.formatDuration(totals.today)
        var details: [String] = []
        if let goal = snapshot.dailyGoal, goal.isEnabled, goal.targetSeconds.isFinite, goal.targetSeconds > 0 {
            title += " · 目标" + TimeMath.formatDuration(goal.targetSeconds)
            details.append(totals.goal >= goal.floorSeconds ? "保底已达成" : "保底还差" + TimeMath.formatDuration(goal.floorSeconds - totals.goal))
        }
        if let active = facts.active, active.status == .paused {
            let pausedAt = ReminderDayFacts.pauseStart(active)
            details.append("「\(active.title)」已暂停" + TimeMath.formatDuration(max(0, now.timeIntervalSince(pausedAt))))
            details.append("\(ReminderPresentation.clock(pausedAt, boundary: boundary))起")
        }
        details.append("已忽略\(statistics.ignoredRounds)轮")
        details.append("\(ReminderPresentation.clock(cutoff, boundary: boundary))收工")
        return ReminderPrompt(id: id, kind: .wrapUp, level: level, title: title,
                              detail: details.joined(separator: " · "), actions: [])
    }

    // MARK: - 副作用去重与额度

    private mutating func emit(_ active: inout Round, prompt: ReminderPrompt,
                               notificationsAvailable: Bool, output: inout ReminderOutput) {
        guard presence.state == .present else { return }
        if prompt.level == .notification, !active.notificationAttempted {
            active.notificationAttempted = true
            if notificationsAvailable { deliver(prompt, output: &output) }
        }
        if prompt.level == .panel, !active.panelAttempted || shownPanel?.id == active.id {
            active.panelAttempted = true
            present(prompt, output: &output)
        }
    }

    private mutating func deliver(_ prompt: ReminderPrompt, output: inout ReminderOutput) {
        guard let currentDay, var day = days[currentDay] else { return }
        let existing = day.notificationIDs.contains(prompt.id)
        guard existing || day.statistics.notificationCount < Self.dailyNotificationLimit else { return }
        if !existing {
            day.notificationIDs.insert(prompt.id)
            day.statistics.notificationCount += 1
            days[currentDay] = day
        }
        guard delivered[prompt.id] != prompt else { return }
        delivered[prompt.id] = prompt
        output.notifications.append(prompt)
    }

    private mutating func present(_ prompt: ReminderPrompt, output: inout ReminderOutput) {
        guard let currentDay, var day = days[currentDay] else { return }
        let existing = day.panelIDs.contains(prompt.id)
        guard existing || day.statistics.panelCount < Self.dailyPanelLimit else { return }
        if !existing {
            day.panelIDs.insert(prompt.id)
            day.statistics.panelCount += 1
            days[currentDay] = day
        }
        guard shownPanel != prompt else { return }
        if let shownPanel, shownPanel.id != prompt.id { withdraw(shownPanel.id) }
        shownPanel = prompt
        output.panel = prompt
    }

    private mutating func withdraw(_ id: UUID) {
        withdrawNotification(id)
        if restoredPanelIDs.remove(id) != nil { pendingWithdrawals.insert(id) }
        if shownPanel?.id == id {
            shownPanel = nil
            pendingWithdrawals.insert(id)
        }
    }

    private mutating func withdrawNotification(_ id: UUID) {
        let submitted = delivered.removeValue(forKey: id) != nil
        let restored = restoredNotificationIDs.remove(id) != nil
        if submitted || restored {
            pendingWithdrawals.insert(id)
            if shownPanel?.id == id {
                shownPanel = nil
                // 撤回 ID 同时收起浮窗。有效轮次须允许同 ID 重新呈现，沿用原额度。
                if round?.id == id { round?.panelAttempted = false }
                if wrapUp?.id == id { wrapUp?.panelAttempted = false }
            }
        }
    }

    mutating func retireRound(confirming snapshot: WorkspaceSnapshot? = nil) {
        guard let round else { return }
        if let snapshot, let action = pendingActions[round.id] {
            let committed: Bool
            switch action {
            case .resume:
                committed = snapshot.sessions.contains { $0.id == round.context.sessionID && $0.status == .running }
            case .end:
                committed = snapshot.sessions.contains { $0.id == round.context.sessionID && $0.status == .ended }
            case .start(let title):
                committed = snapshot.sessions.contains { $0.status == .running && $0.title == title }
            default: committed = false
            }
            if committed { countExecuted() }
        }
        pendingActions.removeValue(forKey: round.id)
        withdraw(round.id)
        self.round = nil
    }

    mutating func retireWrapUp() {
        if let wrapUp { withdraw(wrapUp.id) }
        wrapUp = nil
    }

    private mutating func countExecuted() {
        if let currentDay { days[currentDay]?.statistics.executedRounds += 1 }
    }

    private mutating func countIgnored() {
        if let currentDay { days[currentDay]?.statistics.ignoredRounds += 1 }
    }

    struct DayState: Sendable {
        var statistics = ReminderStatistics()
        var notificationIDs: Set<UUID> = []
        var panelIDs: Set<UUID> = []
        var startDismissed = false
        var hasFocused = false
        var wrapUpAttempted = false
    }

    enum Context: Equatable, Sendable {
        case start(Date)
        case pause(UUID, Date)
        case wrapUp(Date)
        var date: Date { switch self { case .start(let date), .pause(_, let date), .wrapUp(let date): date } }
        var kind: ReminderKind { switch self { case .start: .start; case .pause: .pause; case .wrapUp: .wrapUp } }
        var sessionID: UUID? { switch self { case .start, .wrapUp: nil; case .pause(let id, _): id } }
    }

    struct Round: Sendable {
        var id = UUID()
        let context: Context
        var began: Date
        let immediate: Bool
        var level: ReminderLevel?
        var notificationAttempted = false
        var panelAttempted = false
        var lastAdvancedAt: Date?
        var usedReturn = false
        var promotedPresence: TimeInterval?
        var restoredPresenceSeconds: TimeInterval = 0
    }

    struct PaceKey: Equatable, Sendable {
        let day: CalendarDay
        let timeZone: String
        let startHour: Int
        let endMinutes: Int
        let categories: [UUID]?
    }

    struct Configuration: Equatable, Sendable {
        let timeZone: String
        let startHour: Int
        let endMinutes: Int
        let preferences: ReminderPreferences
        let goal: DailyGoal?

        init(_ snapshot: WorkspaceSnapshot) {
            timeZone = snapshot.timeZoneIdentifier
            startHour = snapshot.dayStartHour
            endMinutes = snapshot.endOfDayMinutes
            preferences = snapshot.reminderPreferences
            goal = snapshot.dailyGoal
        }

        func wrapUpChanged(from other: Self) -> Bool {
            timeZone != other.timeZone || startHour != other.startHour || endMinutes != other.endMinutes
                || preferences.wrapUpEnabled != other.preferences.wrapUpEnabled
                || preferences.wrapUpLeadMinutes != other.preferences.wrapUpLeadMinutes || goal != other.goal
        }
    }
}
