/**
 * [INPUT]: 依赖记录标识、日期和 Observation。
 * [OUTPUT]: 提供唯一工作台的页面定位、开发预览权限与编辑拦截反馈。
 * [POS]: 编辑期间锁定页面；浮窗只唤起现有草稿，导航不提交业务快照。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

enum WorkbenchPage: String, CaseIterable, Identifiable {
    case overview = "概览", records = "记录", plan = "计划", preview = "界面预览", settings = "设置"
    var id: Self { self }
}

enum PlanEditorTarget: Identifiable {
    case dailyGoal
    case countdown(CountdownRecord)

    var id: String {
        switch self {
        case .dailyGoal: "daily-goal"
        case .countdown(let record): "countdown.\(record.id.uuidString)"
        }
    }
}

@Observable @MainActor
final class WorkbenchNavigation {
    private let identity: AppIdentity
    private var selectedPage: WorkbenchPage = .overview
    var notice: String?
    var canShowPreview: Bool { identity.supportsInterfacePreview }

    init(identity: AppIdentity = .current) { self.identity = identity }
    var page: WorkbenchPage {
        get { selectedPage }
        set {
            guard newValue != .preview || canShowPreview else { return }
            guard newValue == selectedPage || allowNavigation() else { return }
            selectedPage = newValue
        }
    }
    var isPagePresenting = false
    var selectedDate = Date()
    var selectedSessionID: UUID?
    var period: ReviewPeriod = .recent
    var filter: ReviewFilter = .all
    var planEditor: PlanEditorTarget?
    var isPresentingEditor: Bool { isPagePresenting || planEditor != nil }

    func addCountdown(in snapshot: WorkspaceSnapshot, now: Date) {
        let zone = TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current
        let target = TimeMath.calendar(timeZone: zone).date(byAdding: .day, value: 30, to: now) ?? now
        let draft = CountdownRecord(title: "", startDay: CalendarDay(now, timeZone: zone),
            targetDay: CalendarDay(target, timeZone: zone),
            isPinned: snapshot.countdowns.filter { $0.isPinned && !$0.isArchived }.count < 2)
        showCountdownEditor(draft)
    }

    func showPlan() { page = .plan }

    func showSettings() { page = .settings }

    func showPreview() { page = .preview }

    private func allowNavigation() -> Bool {
        guard !isPresentingEditor else {
            notice = "请先保存或取消当前编辑。"
            return false
        }
        notice = nil
        return true
    }

    func showGoalEditor() {
        guard allowNavigation() else { return }
        page = .plan
        planEditor = .dailyGoal
    }

    func showCountdownEditor(_ record: CountdownRecord) {
        guard allowNavigation() else { return }
        page = .plan
        planEditor = .countdown(record)
    }

    func showDay(_ date: Date, sessionID: UUID? = nil, filter: ReviewFilter? = nil) {
        guard allowNavigation() else { return }
        if let filter { self.filter = filter }
        selectedDate = date
        selectedSessionID = sessionID
        page = .records
    }
}
