/**
 * [INPUT]: 依赖 L10n 的双语文案、统计日、分类令牌、FocusHistory、ReminderPreferences 与收工提醒文案规则。
 * [OUTPUT]: 提供三种庆祝、四种仪式、四个主动提醒样本与触发说明。
 * [POS]: 预览的值模型，不引用 SwiftUI，不读取工作区记录。空内容场景也能试播全部状态。
 *        仪式样本由真实历史派生，日期、分类合计、目标等级与纪录保持一致。
 *        示例记录都带分类；试播面板不出现“未分类”。
 *        提醒样本以固定时长倒推计数起点。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum CelebrationSample: CaseIterable, Identifiable {
    case daily, first, milestone
    var id: Self { self }

    var title: String {
        switch self {
        case .daily: L10n.text("日常达成", "Daily goal")
        case .first: L10n.text("首次达成", "First goal")
        case .milestone: L10n.text("连续第 7 天", "7-day streak")
        }
    }

    func celebration(on day: CalendarDay) -> Celebration {
        switch self {
        case .daily: Celebration(day: day, streakDays: 3, isFirstAchievement: false)
        case .first: Celebration(day: day, streakDays: 1, isFirstAchievement: true)
        case .milestone: Celebration(day: day, streakDays: 7, isFirstAchievement: false)
        }
    }
}

enum RitualSample: CaseIterable, Identifiable {
    case floor, record, started, makeup
    var id: Self { self }

    var title: String {
        switch self {
        case .floor: L10n.text("达到保底", "Minimum reached")
        case .record: L10n.text("达成并破纪录", "New personal best")
        case .started: L10n.text("低于保底", "Below minimum")
        case .makeup: L10n.text("补做昨天", "Yesterday’s recap")
        }
    }

    func summary(on today: CalendarDay) -> RitualSummary {
        let day = self == .makeup ? today.adding(days: -1) : today
        let zone = TimeZone(secondsFromGMT: 0)!
        let now = today.date(in: zone).addingTimeInterval(22 * 3600)
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: zone)
        // 示例记录都带分类，试播的分类构成与真实记录同形；“未分类”只属于没选分类的记录。
        let math = CategoryRecord(name: L10n.text("数学", "Math"), createdAt: now, updatedAt: now, colorToken: CategoryPalette.tokens[0])
        let english = CategoryRecord(name: L10n.text("英语", "English"), createdAt: now, updatedAt: now, colorToken: CategoryPalette.tokens[1])
        snapshot.categories = [math, english]
        snapshot.dailyGoal = DailyGoal(targetSeconds: 4 * 3600, floorSeconds: 2 * 3600)
        // 八天既往投入足以派生纪录，且当前普通样本不会进入前三名。
        let mathTitle = L10n.text("导数练习", "Practice derivatives")
        for offset in 1...8 {
            snapshot.sessions.append(session(mathTitle, math, on: day.adding(days: -offset), from: 9, hours: 3, zone: zone))
        }
        let hours: Double = switch self {
        case .floor, .makeup: 2.5
        case .record: 5
        case .started: 0.5
        }
        // 当天六成数学、四成英语，两条记录首尾相接；不足一小时只有数学。
        let mathHours = hours >= 1 ? hours * 0.6 : hours
        snapshot.sessions.append(session(mathTitle, math, on: day, from: 9, hours: mathHours, zone: zone))
        if hours > mathHours {
            snapshot.sessions.append(session(L10n.text("精读", "Close reading"), english, on: day,
                                             from: 9 + mathHours, hours: hours - mathHours, zone: zone))
        }
        return RitualSummary(snapshot: snapshot, history: FocusHistory(snapshot: snapshot, now: now), day: day, now: now)
    }

    private func session(_ title: String, _ category: CategoryRecord, on day: CalendarDay,
                         from startHour: Double, hours: Double, zone: TimeZone) -> SessionRecord {
        let start = day.date(in: zone).addingTimeInterval(startHour * 3600)
        let end = start.addingTimeInterval(hours * 3600)
        var record = SessionRecord(title: title, categoryID: category.id, status: .ended,
                                   createdAt: start, endedAt: end, updatedAt: end)
        record.segments = [SegmentRecord(sessionID: record.id, startedAt: start, endedAt: end)]
        return record
    }
}

// MARK: - 主动提醒

enum ReminderSample: String, CaseIterable, Identifiable {
    case startSuggested, startBlank, pause, wrapUp
    var id: Self { self }

    var title: String {
        switch self {
        case .startSuggested: L10n.text("开工 · 预填上次事项", "Start with last task")
        case .startBlank: L10n.text("开工 · 事项留空", "Start with a blank task")
        case .pause: L10n.text("暂停过久", "Long break")
        case .wrapUp: L10n.text("临近收工", "Time to wrap up")
        }
    }

    /// 开工建议与暂停提醒共用的示例事项。
    static var sessionTitle: String { L10n.text("英语 · 单词与阅读", "English · Vocabulary and reading") }

    var kind: ReminderKind {
        switch self {
        case .startSuggested, .startBlank: .start
        case .pause: .pause
        case .wrapUp: .wrapUp
        }
    }

    /// 只解释这个样本与其他提醒的区别。
    var explanation: String {
        let defaults = ReminderPreferences()
        switch self {
        case .startSuggested, .startBlank:
            return L10n.text("当天还没开工，在电脑前累计 \(defaults.startReminderMinutes) 分钟后提醒。已有专注记录时预填上次的事项名。", "If you haven’t started today, a reminder appears after \(defaults.startReminderMinutes) minutes at your Mac. Your last task is filled in if available.")
        case .pause:
            return L10n.text("暂停后，在电脑前累计 \(defaults.pauseReminderMinutes) 分钟仍未继续。浮窗可以直接继续或结束本次专注。", "After \(defaults.pauseReminderMinutes) minutes at your Mac with the timer paused, you can resume or end the session from the reminder.")
        case .wrapUp:
            return L10n.text("默认提前 \(defaults.wrapUpLeadMinutes) 分钟提醒收尾。在电脑前就提醒一次，计时可继续。错过时段，当天跳过。", "By default, you get one reminder \(defaults.wrapUpLeadMinutes) minutes before wrap-up. Your timer keeps running. If you’re away for the whole window, the reminder is skipped.")
        }
    }

    /// 样本已经过去的时长，秒。
    private var elapsed: TimeInterval {
        switch self {
        case .startSuggested, .startBlank: 32 * 60 + 14
        case .pause: 13 * 60 + 41
        case .wrapUp: 0
        }
    }

    /// now 是试播时刻；计数起点由它倒推，浮窗从样本设定的时长走起。
    func prompt(now: Date, sessionTitle: String) -> ReminderPrompt {
        let since = now.addingTimeInterval(-elapsed)
        let clock = since.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        let passed = TimeMath.formatDuration(elapsed)
        var prompt = ReminderPrompt(id: UUID(), kind: kind,
                                    title: L10n.text("\(clock)到电脑前，已过\(passed)", "At your Mac for \(passed) since \(clock)"),
                                    detail: L10n.text("\(clock)起", "Since \(clock)"), actions: [], since: since)
        switch self {
        case .startSuggested:
            prompt.actions = [.start(title: sessionTitle)]
        case .startBlank:
            break
        case .pause:
            prompt.title = L10n.text("「\(sessionTitle)」已暂停\(passed)", "“\(sessionTitle)” paused for \(passed)")
            prompt.actions = [.resume, .end]
            prompt.stakes = L10n.text("今日目标还差3时20分 · 距收工8时20分", "3h 20m to goal · 8h 20m until wrap-up")
        case .wrapUp:
            return ReminderPresentation.wrapUp(id: prompt.id, clock: "23:30",
                                               remaining: TimeInterval(ReminderPreferences().wrapUpLeadMinutes * 60))
        }
        return prompt
    }
}
