/**
 * [INPUT]: L10n、依赖工作区快照、DayFocusTotals、注入时间、PresenceEvent、ReminderPace 分界与 ReminderAction 的稍后时长。
 * [OUTPUT]: 提供 ReminderEngine、ReminderOutput 与 ReminderStatistics。输出菜单栏呈现、浮窗、撤回与到达提交意图。
 * [POS]: 提醒的纯值状态机。按实际到达时刻筛选统计日。外壳执行副作用，WorkspaceState 提交记录；最近事项移除会刷新开工建议。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct ReminderOutput: Equatable, Sendable {
    var presentation: MenuBarPresentation
    /// 仅在显示或内容变化时返回；nil 表示保持当前浮窗。
    var panel: ReminderPrompt?
    /// 按 ID 撤回提醒浮窗，不关闭普通计时窗口。
    var withdrawIDs: [UUID] = []
    /// 每个到达只输出一次；调用方负责可靠提交与失败重试。
    var arrivals: [ArrivalRecord] = []
    /// 完整账本快照。调用方保存成功后再交付本次系统副作用。
    var ledger: [ReminderDayLedger] = []
}

struct ReminderStatistics: Equatable, Sendable {
    var executedRounds = 0
    var ignoredRounds = 0
}

struct ReminderEngine: Sendable {
    private static let snoozePresenceSeconds = TimeInterval(ReminderAction.snoozePresenceMinutes * 60)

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
    private var shownPanel: ReminderPrompt?
    private var pendingActions: [UUID: ReminderAction] = [:]
    var pendingWithdrawals: Set<UUID> = []
    /// 按统计日升序排列，每日一条。导出沿用数组的值语义。
    var ledgerHistory: [ReminderDayLedger] = []
    var suppressedPause: Context?
    var snooze: Snooze?
    var startBaseline: Date?
    var cachedSessions: [SessionRecord]?
    var cachedHiddenRecents: Set<UUID> = []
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

    mutating func evaluate(snapshot: WorkspaceSnapshot, now: Date, focus: DayFocusTotals? = nil) -> ReminderOutput {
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
        if configuration != nextConfiguration { paceEvaluatedMinute = nil }
        configuration = nextConfiguration
        if let lastEvaluatedAt, now < lastEvaluatedAt {
            retireRound()
            retireWrapUp()
            snooze = nil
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
                dayState.statistics.executedRounds = max(dayState.statistics.executedRounds, carriedState.statistics.executedRounds)
                dayState.statistics.ignoredRounds = max(dayState.statistics.ignoredRounds, carriedState.statistics.ignoredRounds)
                if sameStatisticalDay {
                    dayState.startDismissed = dayState.startDismissed || carriedState.startDismissed
                    dayState.hasFocused = dayState.hasFocused || carriedState.hasFocused
                    dayState.wrapUpAttempted = dayState.wrapUpAttempted || carriedState.wrapUpAttempted
                }
            }
            days[dayStart] = dayState
            suppressedPause = retainedPause
            snooze = nil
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
        let arrival = snapshot.firstArrival(since: dayStart, through: now) ?? emittedArrivals[day]
        refreshFacts(snapshot: snapshot, now: now, focus: focus)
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
        let lead = preferences.wrapUpLeadMinutes
        let wrapUpBegins = cutoff.addingTimeInterval(-TimeInterval(lead) * 60)
        // 提前 0 分钟时，允许时钟在收工这一分钟内显示到点提醒。
        let wrapUpEnds = lead == 0 ? cutoff.addingTimeInterval(60) : cutoff
        let wrapUpWindow = validCutoff && preferences.wrapUpEnabled && now >= wrapUpBegins && now < wrapUpEnds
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
        if context == nil { startBaseline = now }
        if snooze?.context != context { snooze = nil }
        let snoozeReady = snooze.map { $0.confirmedSeconds + presence.elapsed(since: $0.began) >= Self.snoozePresenceSeconds } ?? false
        if snoozeReady { snooze = nil }
        if round == nil, let context, context != suppressedPause, snooze == nil {
            let began = max(context.date, max(launchedAt, startBaseline ?? dayStart))
            round = Round(context: context, began: snoozeReady ? now : began, isReady: snoozeReady)
        }
        if var active = round, presence.state == .present {
            markReady(&active, preferences: preferences, now: now)
            round = active
            if active.isReady {
                present(makePrompt(round: active, snapshot: snapshot, facts: facts, now: now,
                                   cutoff: cutoff, boundary: boundary), output: &output)
            }
        }
        presence.returns.removeAll()

        let wrapUpAllowed = wrapUpWindow && (snapshot.ritualState.lastRitualDay.map { $0 < day } ?? true)
        if !wrapUpAllowed {
            retireWrapUp()
        } else if presence.state == .present && (lead != 0 || presence.hasBeenPresent(since: cutoff)) {
            if wrapUp == nil, days[dayStart]?.wrapUpAttempted != true {
                wrapUp = Round(context: .wrapUp(wrapUpBegins), began: now, isReady: true)
            }
            if let wrapUp {
                days[dayStart]?.wrapUpAttempted = true
                let prompt = ReminderPresentation.wrapUp(id: wrapUp.id,
                    clock: ReminderPresentation.clock(cutoff, boundary: boundary), remaining: cutoff.timeIntervalSince(now))
                present(prompt, output: &output)
            }
        }
        output.presentation = ReminderPresentation.menu(snapshot: snapshot, facts: facts, now: now,
                                                         cutoff: cutoff, thresholds: paceThresholds,
                                                         cachedPaceSeverity: menuPaceSeverity)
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
            case .snooze:
                countExecuted()
                retireRound()
                snooze = Snooze(context: active.context, began: now)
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

    /// 未呈现的内容须在回归后按同一 ID 重算。
    mutating func deferPanel(_ id: UUID) {
        if shownPanel?.id == id { shownPanel = nil }
    }

    // MARK: - 日内事实与历史缓存

    private mutating func confirmArrivals(snapshot: WorkspaceSnapshot, boundary: DayBoundary, now: Date,
                                         output: inout ReminderOutput) {
        for date in presence.arrivals where date <= now {
            let day = boundary.day(containing: date)
            guard emittedArrivals[day] == nil, !snapshot.hasArrival(in: boundary.interval(of: day)) else { continue }
            let arrival = ArrivalRecord(day: day, arrivedAt: date)
            emittedArrivals[day] = arrival
            output.arrivals.append(arrival)
        }
        presence.arrivals.removeAll { $0 <= now }
    }

    private mutating func refreshFacts(snapshot: WorkspaceSnapshot, now: Date, focus: DayFocusTotals?) {
        let categories = snapshot.dailyGoal?.categoryIDs
        guard facts == nil || cachedSessions != snapshot.sessions || cachedCategories != categories
                || cachedHiddenRecents != snapshot.hiddenRecentSessionIDs else { return }
        if let cachedSessions, Set(cachedSessions.map(\.id)) != Set(snapshot.sessions.map(\.id)) {
            retireRound(confirming: snapshot)
            startBaseline = now
        } else if let round, case .pause(let id, let pausedAt) = round.context,
                  !snapshot.sessions.contains(where: {
                      $0.id == id && $0.status == .paused && ReminderDayFacts.pauseStart($0) == pausedAt
                  }) {
            retireRound(confirming: snapshot)
        }
        cachedHiddenRecents = snapshot.hiddenRecentSessionIDs
        cachedSessions = snapshot.sessions
        cachedCategories = categories
        facts = ReminderDayFacts(snapshot: snapshot, now: now, focus: focus)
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

    // MARK: - 浮窗时机与内容

    private func markReady(_ active: inout Round, preferences: ReminderPreferences, now: Date) {
        guard !active.isReady else { return }
        let isPause = active.context.kind == .pause
        let threshold = TimeInterval(isPause ? preferences.pauseReminderMinutes : preferences.startReminderMinutes) * 60
        let elapsed = active.restoredPresenceSeconds + presence.elapsed(since: active.began)
        let longPauseReturn = isPause && now.timeIntervalSince(active.context.date) >= threshold
            && presence.returns.contains { $0 >= active.context.date && $0 <= now }
        active.isReady = elapsed >= threshold || longPauseReturn
    }

    private func makePrompt(round: Round, snapshot: WorkspaceSnapshot, facts: ReminderDayFacts,
                            now: Date, cutoff: Date, boundary: DayBoundary) -> ReminderPrompt {
        let title: String
        let actions: [ReminderAction]
        let since = round.context.date
        if round.context.kind == .pause {
            let name = facts.active?.title ?? L10n.text("当前事项", "Current task")
            let elapsed = TimeMath.formatDuration(max(0, now.timeIntervalSince(round.context.date)))
            title = L10n.text("「\(name)」已暂停\(elapsed)", "“\(name)” paused for \(elapsed)")
            actions = [.resume, .end]
        } else {
            title = L10n.text("\(ReminderPresentation.clock(since, boundary: boundary))到电脑前，已过\(TimeMath.formatDuration(max(0, now.timeIntervalSince(since))))", "At your Mac since \(ReminderPresentation.clock(since, boundary: boundary)) · \(TimeMath.formatDuration(max(0, now.timeIntervalSince(since))))")
            let suggestion = facts.latestTitle.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
            actions = suggestion.map { [.start(title: $0)] } ?? []
        }
        let stakes = round.context.kind == .pause
            ? pauseStakes(goal: snapshot.dailyGoal, measured: facts.totals(at: now).goal, now: now, cutoff: cutoff)
            : nil
        return ReminderPrompt(id: round.id, kind: round.context.kind, title: title,
                              detail: L10n.text("\(ReminderPresentation.clock(since, boundary: boundary))起", "Since \(ReminderPresentation.clock(since, boundary: boundary))"),
                              actions: actions, since: since, stakes: stakes)
    }

    private func pauseStakes(goal: DailyGoal?, measured: TimeInterval, now: Date, cutoff: Date) -> String? {
        var parts: [String] = []
        if let goal, goal.isEnabled, goal.targetSeconds.isFinite, goal.targetSeconds > measured {
            let gap = TimeMath.formatDuration(goal.targetSeconds - measured)
            parts.append(L10n.text("今日目标还差\(gap)", "\(gap) to goal"))
        }
        if cutoff > now {
            let left = TimeMath.formatDuration(cutoff.timeIntervalSince(now))
            parts.append(L10n.text("距收工\(left)", "\(left) until wrap-up"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - 浮窗去重与撤回

    private mutating func present(_ prompt: ReminderPrompt, output: inout ReminderOutput) {
        guard shownPanel != prompt else { return }
        if let shownPanel, shownPanel.id != prompt.id { withdraw(shownPanel.id) }
        shownPanel = prompt
        output.panel = prompt
    }

    private mutating func withdraw(_ id: UUID) {
        if shownPanel?.id == id { shownPanel = nil }
        pendingWithdrawals.insert(id)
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
        if round.isReady { withdraw(round.id) }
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
        var isReady = false
        var restoredPresenceSeconds: TimeInterval = 0
    }

    struct Snooze: Sendable {
        let context: Context
        var began: Date
        var confirmedSeconds: TimeInterval = 0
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

    }
}

extension WorkspaceSnapshot {
    /// 切换时区或日界后，按实际时刻重归日。回拨时只采用已到达的事实。
    func firstArrival(since dayStart: Date, through now: Date) -> ArrivalRecord? {
        arrivals.lazy.filter {
            $0.arrivedAt.timeIntervalSinceReferenceDate.isFinite && $0.arrivedAt >= dayStart && $0.arrivedAt <= now
        }.min { $0.arrivedAt < $1.arrivedAt }
    }

    /// 登记时对整个统计日去重，保留时钟回拨前已确认的到达。
    func hasArrival(in day: DateInterval) -> Bool {
        arrivals.contains {
            $0.arrivedAt.timeIntervalSinceReferenceDate.isFinite && $0.arrivedAt >= day.start && $0.arrivedAt < day.end
        }
    }
}
