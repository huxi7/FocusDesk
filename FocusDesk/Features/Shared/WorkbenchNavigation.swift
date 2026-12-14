/**
 * [INPUT]: L10n、依赖记录标识、DayBoundary 的统计日和 Observation。
 * [OUTPUT]: 提供最近事项管理直达、页面定位、计划页内的目标与倒计时编辑、开发预览权限与编辑拦截反馈。
 * [POS]: 编辑期间锁定页面；浮窗只唤起现有草稿，导航不提交业务快照。
 *        WorkbenchPage 的声明顺序即侧栏顺序：分类排在计划之后，预览与设置固定在侧栏底部。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

enum WorkbenchPage: String, CaseIterable, Identifiable {
    case overview = "概览", records = "记录", plan = "计划", categories = "分类"
    case preview = "界面预览", settings = "设置"

    var title: String {
        switch self {
        case .overview: L10n.text(rawValue, "Overview")
        case .records: L10n.text(rawValue, "Records")
        case .plan: L10n.text(rawValue, "Plan")
        case .categories: L10n.text(rawValue, "Categories")
        case .preview: L10n.text(rawValue, "Preview")
        case .settings: L10n.text(rawValue, "Settings")
        }
    }
    var id: Self { self }
}

enum CategorySection: String, CaseIterable {
    case categories = "分类", recentItems = "最近事项"

    var title: String {
        switch self {
        case .categories: L10n.text(rawValue, "Categories")
        case .recentItems: L10n.text(rawValue, "Recent tasks")
        }
    }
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
    private let allowsPreview: Bool
    private var selectedPage: WorkbenchPage = .overview
    var notice: String?
    var canShowPreview: Bool { allowsPreview }

    init(allowsPreview: Bool = AppIdentity.currentShowsInterfacePreview) {
        self.allowsPreview = allowsPreview
    }

    init(identity: AppIdentity, infoPlistFlag: Bool? = nil) {
        self.allowsPreview = identity.supportsInterfacePreview(infoPlistFlag: infoPlistFlag)
    }
    var page: WorkbenchPage {
        get { selectedPage }
        set {
            guard newValue != .preview || canShowPreview else { return }
            guard newValue == selectedPage || allowNavigation() else { return }
            selectedPage = newValue
        }
    }
    var categorySection: CategorySection = .categories
    var isPagePresenting = false
    var selectedDate = Date()
    var selectedSessionID: UUID?
    var period: ReviewPeriod = .recent
    var filter: ReviewFilter = .all
    var planEditor: PlanEditorTarget?
    var isPresentingEditor: Bool { isPagePresenting || planEditor != nil }

    func addCountdown(in snapshot: WorkspaceSnapshot, now: Date) {
        let today = DayBoundary(snapshot).day(containing: now)
        let draft = CountdownRecord(title: "", startDay: today, targetDay: today.adding(days: 30),
            isPinned: snapshot.countdowns.filter { $0.isPinned && !$0.isArchived }.count < 2)
        showCountdownEditor(draft)
    }

    func showPlan() { page = .plan }

    func showRecentItems() {
        guard allowNavigation() else { return }
        page = .categories
        categorySection = .recentItems
    }

    func showSettings() { page = .settings }

    func showPreview() { page = .preview }

    private func allowNavigation() -> Bool {
        guard !isPresentingEditor else {
            notice = L10n.text("请先保存或取消当前编辑。", "Save or cancel your edits first.")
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
