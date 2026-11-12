/**
 * [INPUT]: 依赖 Foundation 与 DayBoundary 的公历统计日、日界和分钟钟点反解。
 * [OUTPUT]: 提供菜单栏与提醒偏好 ReminderPreferences、明天第一件事 NextFirstTask、到达记录 ArrivalRecord，以及统计日收工时刻 DayBoundary.endOfDay。
 * [POS]: 第一阶段的数据契约，随 WorkspaceSnapshot 保存。范围常量供界面与 SnapshotValidator 共用；持久化与版本由 Persistence 负责。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

/// 菜单栏展示与提醒的用户偏好。缺失的字段按默认值解码，旧数据不需要补写。
struct ReminderPreferences: Codable, Equatable, Sendable {
    enum IdleDisplay: String, Codable, CaseIterable, Sendable { case remaining, todayTotal }
    enum PausedDisplay: String, Codable, CaseIterable, Sendable { case pauseElapsed, sessionTotal }
    enum AlertStyle: String, Codable, CaseIterable, Sendable { case coloredText, dot }
    enum PaceMode: String, Codable, CaseIterable, Sendable { case automatic, manual }

    // MARK: 菜单栏

    var showsTitle = true
    var idleDisplay = IdleDisplay.remaining
    var pausedDisplay = PausedDisplay.pauseElapsed
    var alertStyle = AlertStyle.coloredText

    // MARK: 提醒

    var startReminderEnabled = true
    /// 到达后在场满该分钟数仍未开始专注，进入第①级。
    var startReminderMinutes = 30
    var pauseReminderEnabled = true
    /// 暂停的在场时间满该分钟数，进入第①级。
    var pauseReminderMinutes = 10
    /// 相邻两级之间需要的在场分钟数。
    var escalationMinutes = 5
    /// 关闭时同时取消配速颜色、原因和保底文案切换；不影响开工、暂停、收工提醒。
    var paceColorEnabled = true
    var paceMode = PaceMode.automatic
    /// 手动分界，单位为百分比：达到橙线显示橙色，超过红线显示红色。
    var manualAttentionPercent = 40
    var manualCriticalPercent = 60
    var wrapUpEnabled = true
    /// 收工前多少分钟发收工提醒。
    var wrapUpLeadMinutes = 30

    static let startReminderRange = 5...120
    static let pauseReminderRange = 1...60
    static let escalationRange = 1...30
    static let wrapUpLeadRange = 0...120
    static let percentRange = 1...100
}

extension ReminderPreferences {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = ReminderPreferences()
        func read<Value: Decodable>(_ key: CodingKeys, _ defaultValue: Value) throws -> Value {
            try values.decodeIfPresent(Value.self, forKey: key) ?? defaultValue
        }
        showsTitle = try read(.showsTitle, fallback.showsTitle)
        idleDisplay = try read(.idleDisplay, fallback.idleDisplay)
        pausedDisplay = try read(.pausedDisplay, fallback.pausedDisplay)
        alertStyle = try read(.alertStyle, fallback.alertStyle)
        startReminderEnabled = try read(.startReminderEnabled, fallback.startReminderEnabled)
        startReminderMinutes = try read(.startReminderMinutes, fallback.startReminderMinutes)
        pauseReminderEnabled = try read(.pauseReminderEnabled, fallback.pauseReminderEnabled)
        pauseReminderMinutes = try read(.pauseReminderMinutes, fallback.pauseReminderMinutes)
        escalationMinutes = try read(.escalationMinutes, fallback.escalationMinutes)
        paceColorEnabled = try read(.paceColorEnabled, fallback.paceColorEnabled)
        paceMode = try read(.paceMode, fallback.paceMode)
        manualAttentionPercent = try read(.manualAttentionPercent, fallback.manualAttentionPercent)
        manualCriticalPercent = try read(.manualCriticalPercent, fallback.manualCriticalPercent)
        wrapUpEnabled = try read(.wrapUpEnabled, fallback.wrapUpEnabled)
        wrapUpLeadMinutes = try read(.wrapUpLeadMinutes, fallback.wrapUpLeadMinutes)
    }
}

/// 收工时写下的“明天第一件事”。只在 day 这个统计日预填开始表单和开工提醒。
struct NextFirstTask: Codable, Equatable, Sendable {
    var day: CalendarDay
    var title: String
}

/// 统计日内第一次“离开 ≥ 3 小时后回来”的时刻；每个统计日至多一条。
struct ArrivalRecord: Codable, Equatable, Sendable {
    var day: CalendarDay
    var arrivedAt: Date
}

extension DayBoundary {
    /// 统计日的收工时刻。minutes 为自午夜起的分钟数；早于日界钟点时落在次日凌晨。
    /// 缺失钟点取跳变瞬间，重复钟点取第一次，分钟不再作为真实时长叠加。
    /// minutes 等于日界钟点时没有意义，由校验拒绝。
    func endOfDay(_ day: CalendarDay, minutes: Int) -> Date {
        let calendarDay = minutes < startHour * 60 ? day.adding(days: 1) : day
        return instant(hour: minutes / 60, minute: minutes % 60, on: calendarDay)
    }
}
