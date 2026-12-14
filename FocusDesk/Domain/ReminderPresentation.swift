/**
 * [INPUT]: L10n、依赖快照片段、每日目标、TimeMath 时长格式与 ReminderContract 的呈现值。
 * [OUTPUT]: 提供日内贡献缓存、菜单栏事实与收工倒计时。关闭配速不切换菜单栏保底文案。
 * [POS]: 引擎的只读呈现层。开工预填跳过已从最近事项移除的记录。关闭片段缓存，开放片段按 now 延伸；不写计时记录。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct ReminderDayFacts: Sendable {
    var closedTotal: TimeInterval = 0
    var closedGoal: TimeInterval = 0
    var open: [(start: Date, end: Date, included: Bool)] = []
    var active: SessionRecord?
    var latestTitle: String?
    var hasConfirmedWork = false

    init(snapshot: WorkspaceSnapshot, now: Date) {
        let boundary = DayBoundary(snapshot)
        let interval = boundary.interval(containing: now)
        active = snapshot.sessions.first { $0.status != .ended }
        latestTitle = snapshot.sessions.lazy.filter {
            !snapshot.hiddenRecentSessionIDs.contains($0.id) && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
            .max { Self.latest($0) < Self.latest($1) }?.title
        for session in snapshot.sessions {
            if session.segments.contains(where: {
                $0.startedAt <= now && $0.startedAt < interval.end
                    && ($0.endedAt ?? now) >= interval.start
                    && ($0.startedAt >= interval.start || ($0.endedAt ?? now) > interval.start)
            }) { hasConfirmedWork = true }
            let included = snapshot.dailyGoal?.categoryIDs.map { ids in
                session.categoryID.map(ids.contains) ?? false
            } ?? true
            var closed = session
            closed.segments = session.segments.filter {
                guard let end = $0.endedAt else { return false }
                return end.timeIntervalSinceReferenceDate.isFinite && $0.startedAt.timeIntervalSinceReferenceDate.isFinite
                    && end >= $0.startedAt
            }
            let seconds = TimeMath.contribution(of: closed, on: now, boundary: boundary, now: now)
            closedTotal += seconds
            if included { closedGoal += seconds }
            for segment in session.segments where segment.endedAt == nil {
                guard segment.startedAt.timeIntervalSinceReferenceDate.isFinite else { continue }
                open.append((max(segment.startedAt, interval.start), interval.end, included))
            }
        }
    }

    func totals(at now: Date) -> (today: TimeInterval, goal: TimeInterval) {
        open.reduce((closedTotal, closedGoal)) { result, span in
            let seconds = max(0, min(now, span.end).timeIntervalSince(span.start))
            return (result.0 + seconds, result.1 + (span.included ? seconds : 0))
        }
    }

    static func pauseStart(_ session: SessionRecord) -> Date {
        session.segments.compactMap(\.endedAt).max() ?? session.createdAt
    }

    private static func latest(_ session: SessionRecord) -> Date {
        session.segments.map { $0.endedAt ?? $0.startedAt }.max() ?? session.createdAt
    }
}

enum ReminderPresentation {
    static func pace(goal: DailyGoal?, contribution: TimeInterval, remainingTime: TimeInterval,
                     thresholds: PaceThresholds) -> ReminderSeverity {
        guard let goal, goal.isEnabled, goal.targetSeconds.isFinite, goal.targetSeconds > 0,
              contribution.isFinite, remainingTime.isFinite, remainingTime > 0 else { return .normal }
        let remaining = max(0, goal.targetSeconds - contribution)
        guard remaining > 0 else { return .normal }
        let ratio = remaining / remainingTime
        if ratio > thresholds.critical { return .critical }
        return ratio >= thresholds.attention ? .attention : .normal
    }

    static func menu(snapshot: WorkspaceSnapshot, facts: ReminderDayFacts, now: Date, cutoff: Date,
                     thresholds: PaceThresholds, cachedPaceSeverity: ReminderSeverity? = nil) -> MenuBarPresentation {
        let preferences = snapshot.reminderPreferences
        var hint: String?
        var goalProgress: Double?
        func result(_ text: String, _ severity: ReminderSeverity, _ accessibility: String) -> MenuBarPresentation {
            MenuBarPresentation(text: text, severity: severity, style: preferences.alertStyle,
                                accessibilityText: accessibility + (hint.map { L10n.text("，", ", ") + $0 } ?? ""), hint: hint,
                                goalProgress: goalProgress)
        }
        if snapshot.recovery?.isPending == true {
            return result(L10n.text("待确认", "Review"), .normal, L10n.text("FocusDesk，计时待确认", "FocusDesk, time needs review"))
        }
        let totals = facts.totals(at: now)
        // 目标环在计时、暂停与空闲时都显示；进度不受收工钟点影响。
        if let goal = snapshot.dailyGoal, goal.isEnabled, goal.targetSeconds.isFinite, goal.targetSeconds > 0 {
            goalProgress = min(1, max(0, totals.goal / goal.targetSeconds))
        }
        let paceSeverity = preferences.paceColorEnabled
            ? (cachedPaceSeverity ?? pace(goal: snapshot.dailyGoal, contribution: totals.goal,
                                          remainingTime: cutoff.timeIntervalSince(now), thresholds: thresholds)) : .normal
        let floorReached = snapshot.dailyGoal.map { totals.goal >= $0.floorSeconds } ?? false
        let effectivePace = paceSeverity == .critical && floorReached ? .normal : paceSeverity
        let severity = now <= cutoff ? effectivePace : .normal
        if severity != .normal {
            hint = severity == .critical ? L10n.text("优先保底", "Prioritize minimum") : L10n.text("配速偏紧 · 留意目标剩余时间", "Time is tight. Check your remaining goal.")
        }
        if let session = facts.active {
            let title = preferences.showsTitle ? String(session.title.prefix(10)) + " " : ""
            let duration = TimeMath.duration(of: session, at: now)
            if session.status == .running {
                hint = nil
                return result(title + TimeMath.clockDuration(duration), .normal,
                              L10n.text("正在专注，\(session.title)，累计\(TimeMath.formatDuration(duration))", "Focusing on \(session.title), total \(TimeMath.formatDuration(duration))"))
            }
            let elapsed = max(0, now.timeIntervalSince(ReminderDayFacts.pauseStart(session)))
            let seconds = preferences.pausedDisplay == .pauseElapsed ? elapsed : duration
            let text = title + L10n.text("暂停 ", "Paused ") + TimeMath.clockDuration(seconds)
            return result(text, severity, L10n.text("\(session.title)，已暂停\(TimeMath.formatDuration(elapsed))，累计专注\(TimeMath.formatDuration(duration))", "\(session.title), paused for \(TimeMath.formatDuration(elapsed)), focus time \(TimeMath.formatDuration(duration))"))
        }
        let today = L10n.text("今日", "Today ") + TimeMath.formatDuration(totals.today)
        if preferences.idleDisplay == .remaining, now < cutoff,
           let goal = snapshot.dailyGoal, goal.isEnabled, goal.targetSeconds.isFinite,
           goal.targetSeconds > totals.goal {
            let remaining = goal.targetSeconds - totals.goal
            let targetGap = TimeMath.formatDuration(remaining)
            let floorRemaining = max(0, goal.floorSeconds - totals.goal)
            if paceSeverity == .critical, floorRemaining > 0, goal.floorSeconds.isFinite {
                let gap = TimeMath.formatDuration(floorRemaining)
                let text = L10n.text("保底还差\(gap)", "\(gap) to minimum")
                return result(text, severity, text + L10n.text("，目标还差\(targetGap)", ", \(targetGap) to goal"))
            }
            // 超过历史红线后按保底判断；保底已达则展示事实。
            if floorRemaining == 0, paceSeverity == .critical {
                return result(today, .normal, L10n.text("今日专注\(TimeMath.formatDuration(totals.today))，保底已达成", "Focus today \(TimeMath.formatDuration(totals.today)), minimum reached"))
            }
            let text = L10n.text("还差\(targetGap)", "\(targetGap) to goal")
            let focused = TimeMath.formatDuration(totals.today)
            return result(text, severity, L10n.text("每日目标\(text)，今日专注\(focused)", "\(text), focus today \(focused)"))
        }
        if snapshot.dailyGoal == nil, totals.today == 0 {
            return result("FocusDesk", severity, L10n.text("FocusDesk，今日尚无专注记录", "FocusDesk, no focus time today"))
        }
        return result(today, severity, L10n.text("今日专注", "Focus today ") + TimeMath.formatDuration(totals.today))
    }

    static func wrapUp(id: UUID, clock: String, remaining: TimeInterval) -> ReminderPrompt {
        let minutes = Int(ceil(max(0, remaining) / 60))
        let title = minutes > 0 ? L10n.text("距收工还有 \(minutes) 分钟", "Wrap up in \(minutes) min") : L10n.text("到计划收工时间了", "Time to wrap up")
        return ReminderPrompt(id: id, kind: .wrapUp, title: title, detail: L10n.text("计划收工 \(clock)", "Scheduled for \(clock)"), actions: [])
    }

    static func clock(_ date: Date, boundary: DayBoundary) -> String {
        let parts = boundary.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
