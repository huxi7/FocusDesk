/**
 * [INPUT]: 依赖 CalendarDay、WorkspaceSnapshot、CategoryPalette 的令牌、FocusHistory 的纯值派生与 ReminderPrompt。
 * [OUTPUT]: 提供三种庆祝、四种仪式和五种主动提醒的固定示例事实。
 * [POS]: 预览的值模型，不引用 SwiftUI，不读取工作区记录。空内容场景也能试播全部状态。
 *        仪式样本由真实历史派生，日期、分类合计、目标等级与纪录保持一致。
 *        示例记录都带分类；试播面板不出现“未分类”。
 *        提醒样本按调用方给的时刻倒推计数起点，文案与引擎产出的同形。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum CelebrationSample: String, CaseIterable, Identifiable {
    case daily = "日常达成", first = "首次达成", milestone = "连续第 7 天"
    var id: Self { self }

    func celebration(on day: CalendarDay) -> Celebration {
        switch self {
        case .daily: Celebration(day: day, streakDays: 3, isFirstAchievement: false)
        case .first: Celebration(day: day, streakDays: 1, isFirstAchievement: true)
        case .milestone: Celebration(day: day, streakDays: 7, isFirstAchievement: false)
        }
    }
}

enum RitualSample: String, CaseIterable, Identifiable {
    case floor = "达到保底", record = "达成并破纪录", started = "低于保底", makeup = "补做昨天"
    var id: Self { self }

    func summary(on today: CalendarDay) -> RitualSummary {
        let day = self == .makeup ? today.adding(days: -1) : today
        let zone = TimeZone(secondsFromGMT: 0)!
        let now = today.date(in: zone).addingTimeInterval(22 * 3600)
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: zone)
        // 示例记录都带分类，试播的分类构成与真实记录同形；“未分类”只属于没选分类的记录。
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: CategoryPalette.tokens[0])
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, colorToken: CategoryPalette.tokens[1])
        snapshot.categories = [math, english]
        snapshot.dailyGoal = DailyGoal(targetSeconds: 4 * 3600, floorSeconds: 2 * 3600)
        // 八天既往投入足以派生纪录，且当前普通样本不会进入前三名。
        for offset in 1...8 {
            snapshot.sessions.append(session("导数练习", math, on: day.adding(days: -offset), from: 9, hours: 3, zone: zone))
        }
        let hours: Double = switch self {
        case .floor, .makeup: 2.5
        case .record: 5
        case .started: 0.5
        }
        // 当天六成数学、四成英语，两条记录首尾相接；不足一小时只有数学。
        let mathHours = hours >= 1 ? hours * 0.6 : hours
        snapshot.sessions.append(session("导数练习", math, on: day, from: 9, hours: mathHours, zone: zone))
        if hours > mathHours {
            snapshot.sessions.append(session("精读", english, on: day, from: 9 + mathHours, hours: hours - mathHours, zone: zone))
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
    case startSuggested = "开工 · 有建议事项", startBlank = "开工 · 无建议事项", startCritical = "开工 · 保底告急"
    case pause = "暂停过久", wrapUp = "临近收工"
    var id: Self { self }

    /// 开工建议与暂停提醒共用的示例事项。
    static let sessionTitle = "英语 · 单词与阅读"

    var kind: ReminderKind {
        switch self {
        case .startSuggested, .startBlank, .startCritical: .start
        case .pause: .pause
        case .wrapUp: .wrapUp
        }
    }

    /// 样本已经过去的时长，秒。
    private var elapsed: TimeInterval {
        switch self {
        case .startSuggested: 20 * 60 + 14
        case .startBlank: 42 * 60 + 5
        case .startCritical: 3 * 3600 + 12 * 60 + 40
        case .pause: 23 * 60 + 41
        case .wrapUp: 0
        }
    }

    /// now 是试播时刻；计数起点由它倒推，浮窗从样本设定的时长走起。
    func prompt(now: Date, sessionTitle: String) -> ReminderPrompt {
        let since = now.addingTimeInterval(-elapsed)
        let clock = since.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        let passed = TimeMath.formatDuration(elapsed)
        var prompt = ReminderPrompt(id: UUID(), kind: kind, level: .panel, title: "\(clock)到电脑前，已过\(passed)",
                                    detail: "\(clock)起 · 第3次提醒", actions: [.open, .snooze], since: since)
        switch self {
        case .startSuggested:
            prompt.actions = [.start(title: sessionTitle), .snooze]
            prompt.stakes = "今日目标还差6时0分 · 距收工5时40分"
        case .startBlank:
            prompt.stakes = "距收工7时15分"
        case .startCritical:
            prompt.actions = [.start(title: sessionTitle), .snooze]
            prompt.stakes = "保底还差2时0分 · 距收工2时35分"
            prompt.severity = .critical
        case .pause:
            prompt.title = "「\(sessionTitle)」已暂停\(passed)"
            prompt.actions = [.resume, .end]
            prompt.stakes = "今日目标还差3时20分 · 距收工4时10分"
        case .wrapUp:
            prompt.title = "今日专注4时32分 · 目标6时0分"
            prompt.detail = "保底已达成 · 已忽略1轮 · 23:30收工"
            prompt.actions = []
            prompt.since = nil
        }
        return prompt
    }
}
