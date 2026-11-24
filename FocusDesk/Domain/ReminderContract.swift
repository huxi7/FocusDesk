/**
 * [INPUT]: 依赖 Foundation 与 ReminderPreferences 的提示样式。
 * [OUTPUT]: 提供在场事件、菜单栏呈现、浮窗内容、动作与稍后时长。
 * [POS]: 提醒引擎与在场来源、菜单栏外壳之间的接口。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

// MARK: - 在场

enum PresenceState: Equatable, Sendable { case present, away }

/// 在场状态的一次切换。date 是状态实际开始的时刻。
struct PresenceEvent: Equatable, Sendable {
    var date: Date
    var state: PresenceState
    /// 时钟或系统读数失真时清除未知区间，保留已确认在场时间。
    var resetsHistory = false
}

/// 在场判断的来源。最近 2 分钟内有键鼠输入、未锁屏、屏幕未熄灭且系统未睡眠时为在场。
@MainActor
protocol PresenceSource: AnyObject {
    /// 当前状态及其开始时刻。
    var current: PresenceEvent { get }
    /// 状态切换或历史失真时回调。普通同状态采样不重复回调。
    var onChange: ((PresenceEvent) -> Void)? { get set }
    func start()
    func stop()
}

// MARK: - 菜单栏

/// 提示的严重程度：常色、橙色、红色。菜单栏取各来源中最严重的一个。
enum ReminderSeverity: Int, Comparable, Sendable {
    case normal, attention, critical
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// 菜单栏状态项的完整内容。外壳只负责渲染，并在开发版加身份前缀。
struct MenuBarPresentation: Equatable, Sendable {
    var text: String
    var severity: ReminderSeverity
    var style: ReminderPreferences.AlertStyle
    var accessibilityText: String
    /// 菜单栏提示的实际原因。普通浮窗和辅助功能共用，不从颜色反推业务。
    var hint: String? = nil
    /// 今日目标进度，取 0 至 1；目标停用、未设置或计时待确认时为 nil，外壳不画目标环。
    /// 进度按目标的分类范围计算，达到 1 时目标环变为实心。
    var goalProgress: Double? = nil
}

// MARK: - 提醒

enum ReminderKind: String, Codable, Equatable, Sendable { case start, pause, wrapUp }

enum ReminderAction: Equatable, Sendable {
    /// 继续暂停中的记录。
    case resume
    /// 结束当前记录。
    case end
    /// 以给定事项名开始专注。
    case start(title: String)
    /// 在电脑前累计满稍后时长后再次弹窗。
    case snooze
    /// 停止当天的开工提醒或结束当晚的收工提醒。
    case dismiss

    /// 引擎与界面共用的稍后时长。
    static let snoozePresenceMinutes = 10
}

/// 一次浮窗提醒的内容，同一轮内容变化时保留 ID。
struct ReminderPrompt: Identifiable, Equatable, Sendable {
    var id: UUID
    var kind: ReminderKind
    /// 例：「英语阅读」已暂停 23 分钟
    var title: String
    /// 例：12:07 起
    var detail: String
    var actions: [ReminderAction]
    /// 浮窗逐秒计数的起点：开工取到达时刻，暂停取暂停时刻。收工提醒不计数，为 nil。
    var since: Date? = nil
    /// 暂停时的目标差额与距收工时长。开工与收工不使用此项。
    var stakes: String? = nil

    var closeAction: ReminderAction { kind == .wrapUp ? .dismiss : .snooze }
}

/// 菜单栏外壳：渲染状态项与主动浮窗。
@MainActor
protocol StatusPresenting: AnyObject {
    func render(_ presentation: MenuBarPresentation)
    /// 提醒模式：不抢焦点，点别处不收起，停留到用户点按钮或关闭。顶部显示提醒事实与额外动作。
    /// 日常浮窗阻挡新提醒时返回 false，协调器保留待呈现内容。
    @discardableResult func presentReminder(_ prompt: ReminderPrompt) -> Bool
    func dismissReminder(_ id: UUID)
    /// 原计时按钮成功提交后回报开始、继续和结束；其余动作表示待执行请求。
    var onReminderAction: ((UUID, ReminderAction) -> Void)? { get set }
}
