/**
 * [INPUT]: 依赖 Foundation 与 ReminderPreferences 的提示样式。
 * [OUTPUT]: 提供在场事件、菜单栏呈现（含今日目标进度）、提醒内容与动作，以及在场来源、系统通知、菜单栏外壳三个协议。
 * [POS]: 第一阶段各模块之间的唯一接口。提醒引擎只产出这些值；外壳、在场服务与通知服务只产生或消费这些值，彼此不直接依赖。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

// MARK: - 在场

enum PresenceState: Equatable, Sendable { case present, away }

/// 在场状态的一次切换。date 是状态实际开始的时刻。
struct PresenceEvent: Equatable, Sendable {
    var date: Date
    var state: PresenceState
    /// 时钟或系统读数失真时清除未证实的离场历史，保持已确认的提醒额度。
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

/// 提醒级别：①菜单栏、②系统通知、③提醒浮窗。
enum ReminderLevel: Int, Codable, Comparable, Sendable {
    case menuBar = 1, notification, panel
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

enum ReminderAction: Equatable, Sendable {
    /// 继续暂停中的记录。
    case resume
    /// 结束当前记录。
    case end
    /// 以给定事项名开始专注。
    case start(title: String)
    /// 稍后：在场 30 分钟后开新一轮开工提醒。
    case snooze
    /// 点开通知本体：以普通模式打开浮窗。
    case open
    /// 关闭提醒浮窗或清除通知；本轮记为已忽略。
    case dismiss
}

/// 一次提醒的内容，只写事实。同一轮提醒升级时 id 不变。
struct ReminderPrompt: Identifiable, Equatable, Sendable {
    var id: UUID
    var kind: ReminderKind
    var level: ReminderLevel
    /// 例：「英语阅读」已暂停 23 分钟
    var title: String
    /// 例：12:07 起 · 第 2 次提醒
    var detail: String
    var actions: [ReminderAction]
    /// 浮窗逐秒计数的起点：开工取到达时刻，暂停取暂停时刻。收工提醒不计数，为 nil。
    var since: Date? = nil
    /// 不开始专注的代价，例：今日目标还差2时0分 · 距收工5时40分。没有可陈述的事实时为 nil。
    var stakes: String? = nil
    /// 浮窗计数的颜色等级。提醒至少为橙色；配速越过红线且保底未达时为红色。
    var severity: ReminderSeverity = .attention
}

/// 第②级的送达通道。
@MainActor
protocol ReminderNotifying: AnyObject {
    /// 已授权或尚未询问时为 true；被拒绝或不可用时为 false，此时跳过第②级。
    var isAvailable: Bool { get }
    /// 发送或替换同一 id 的通知；第一次调用时才请求授权。
    func deliver(_ prompt: ReminderPrompt)
    func withdraw(_ id: UUID)
    /// 用户在通知上选择了动作。
    var onAction: ((UUID, ReminderAction) -> Void)? { get set }
}

/// 菜单栏外壳：渲染状态项，并按两种模式打开浮窗。
@MainActor
protocol StatusPresenting: AnyObject {
    func render(_ presentation: MenuBarPresentation)
    /// 普通模式：与用户点击图标相同，浮窗成为 key。
    func openPanel()
    /// 提醒模式：不抢焦点，点别处不收起，停留到用户点按钮或关闭。顶部显示提醒事实与额外动作。
    func presentReminder(_ prompt: ReminderPrompt)
    func dismissReminder(_ id: UUID)
    /// 原计时按钮成功提交后回报开始、继续和结束；其余动作表示待执行请求。
    var onReminderAction: ((UUID, ReminderAction) -> Void)? { get set }
}
