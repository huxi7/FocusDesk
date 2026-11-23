/**
 * [INPUT]: 依赖计时控制器的快照与仪式账本动作、标签时钟、RitualRule 的规则、FocusHistory 的派生，
 *          以及菜单栏脉冲、达成小卡、仪式面板三个呈现协议。
 * [OUTPUT]: 提供 FeedbackCoordinator：先登记账本再呈现达成庆祝；按规则呈现与收起日结束仪式；
 *           保存真实收束；提供浮窗入口与不登记账本的庆祝试播。仪式试播期间暂停真实仪式求值。
 * [POS]: 正向反馈唯一的副作用边界，与 ReminderCoordinator 同构。规则留在 Domain，写入交回共享控制器。
 *        只面向协议，不认识任何宿主类型。运行与暂停的逐秒求值只读单日汇总；
 *        全量历史只在空闲时与跨过目标的那一刻派生。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@MainActor
final class FeedbackCoordinator {
    /// 全量历史的派生入口。测试替换它来计数，证明逐秒路径不扫描全量。
    typealias HistoryDeriving = @MainActor (WorkspaceSnapshot, Date) -> FocusHistory

    /// 空闲时历史的全部输入。没有开放片段时，历史只随这些事实变化，不随时刻变化。
    /// 字段与 FocusHistory 的 [INPUT] 一一对应；FocusHistory 读取新字段时同步补上。
    private struct HistoryFacts: Equatable {
        let sessions: [SessionRecord]
        let dailyGoal: DailyGoal?
        let dayStartHour: Int
        let timeZoneIdentifier: String
        let today: CalendarDay
    }

    /// 一次“目标尚未达成”的见证。同一统计日、同一把尺子下先有见证，随后达成，才算跨过目标。
    private struct UnmetWitness: Equatable {
        let day: CalendarDay
        let targetSeconds: TimeInterval
        let categoryIDs: [UUID]?
    }

    private let controller: SessionController
    private let ticker: MenuBarTicker
    private let pulse: any GoalPulsePresenting
    private let celebration: any CelebrationPresenting
    private let ritual: any RitualPresenting
    private let interactive: Bool
    private let deriveHistory: HistoryDeriving
    private var workspaceReplacementID: UUID
    private var isRunning = false
    private var generation = UUID()
    /// 上一次求值看到的未达成状态。启动、工作区替换、目标停用与已庆祝之后为 nil。
    private var unmetWitness: UnmetWitness?
    /// 用户从浮窗主动收束的统计日。标记存在期间，未到收工钟点也保持仪式面板。
    private var manualDay: CalendarDay?
    private var idleHistory: (facts: HistoryFacts, history: FocusHistory)?

    init(controller: SessionController, ticker: MenuBarTicker,
         pulse: any GoalPulsePresenting, celebration: any CelebrationPresenting,
         ritual: any RitualPresenting, interactive: Bool = true,
         history: @escaping HistoryDeriving = { FocusHistory(snapshot: $0, now: $1) }) {
        self.controller = controller
        self.ticker = ticker
        self.pulse = pulse
        self.celebration = celebration
        self.ritual = ritual
        self.interactive = interactive
        deriveHistory = history
        workspaceReplacementID = controller.workspace.replacementID
    }

    // MARK: - 生命周期

    func start() {
        guard !isRunning else { return }
        isRunning = true
        generation = UUID()
        // 界面测试与隔离数据目录：不登记、不呈现、不接回调。
        guard interactive else { return }
        resetEvaluationState()
        ritual.onCompleteRitual = { [weak self] day in
            self?.completeRitual(for: day) ?? false
        }
        observeChanges()
        refresh()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        generation = UUID()
        guard interactive else { return }
        ritual.onCompleteRitual = nil
        ritual.dismissRitual()
        resetEvaluationState()
    }

    /// 快照、工作区替换与标签时钟变化时求值。其他浮窗关闭后，装配方调用它让仪式面板恢复。
    func refresh() {
        guard isRunning, interactive else { return }
        reloadReplacedWorkspace()
        evaluateCelebration()
        evaluateRitual()
    }

    /// 浮窗“收束今天”入口。返回是否已呈现。资格由求值按 RitualRule.allowsManualWrapUp 核对。
    @discardableResult
    func presentManualRitual() -> Bool {
        guard isRunning, interactive, !ritual.isPreviewing else { return false }
        reloadReplacedWorkspace()
        manualDay = DayBoundary(controller.snapshot).day(containing: controller.now)
        evaluateRitual()
        return manualDay != nil
    }

    private func observeChanges() {
        guard isRunning else { return }
        let token = generation
        withObservationTracking {
            _ = controller.snapshot
            _ = controller.workspace.replacementID
            _ = ticker.now
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isRunning, self.generation == token else { return }
                self.observeChanges()
                self.refresh()
            }
        }
    }

    /// 导入成功后，旧工作区的手动标记、见证与历史都不能带进新工作区。
    @discardableResult
    private func reloadReplacedWorkspace() -> Bool {
        let replacementID = controller.workspace.replacementID
        guard replacementID != workspaceReplacementID else { return false }
        workspaceReplacementID = replacementID
        resetEvaluationState()
        ritual.resetRitual()
        return true
    }

    private func resetEvaluationState() {
        unmetWitness = nil
        manualDay = nil
        idleHistory = nil
    }

    // MARK: - 达成庆祝

    /// 只庆祝跨过目标的那一刻。顺序：廉价资格、单日汇总、全量历史、登记账本、呈现。
    /// 没有见证就已经达成的情形只登记账本：启动或替换工作区时已达成，或改目标后直接达成。
    /// 迟到的小卡只会打扰用户，激励只由真实专注驱动。
    private func evaluateCelebration() {
        let snapshot = controller.snapshot
        let now = controller.now
        guard RitualRule.awaitsCelebration(snapshot: snapshot, now: now), let goal = snapshot.dailyGoal else {
            unmetWitness = nil
            return
        }
        let today = DayBoundary(snapshot).day(containing: now)
        let witness = UnmetWitness(day: today, targetSeconds: goal.targetSeconds, categoryIDs: goal.categoryIDs)
        guard goal.duration(snapshot: snapshot, on: now, now: now) >= goal.targetSeconds else {
            unmetWitness = witness
            return
        }
        // 登记失败时见证保持原样，下一次求值按同一条路重试。
        guard unmetWitness == witness else {
            controller.perform { try controller.markCelebrated(today) }
            return
        }
        guard let event = RitualRule.celebration(snapshot: snapshot, history: history(snapshot, now: now), now: now),
              controller.perform({ try controller.markCelebrated(event.day) }) else { return }
        unmetWitness = nil
        presentCelebration(event)
    }

    /// 只呈现、不登记。真实庆祝保存账本之后也走此出口，两种效果在同一个主线程调用中开始。
    func presentCelebration(_ event: Celebration) {
        pulse.pulseGoalAchieved()
        celebration.presentCelebration(event)
    }

    // MARK: - 日结束仪式

    /// 呈现方的两个动作都幂等。面板被其他浮窗挡住时，下一次求值再次呈现即可。
    private func evaluateRitual() {
        guard !ritual.isPreviewing else { return }
        let snapshot = controller.snapshot
        let now = controller.now
        // 计时进行中不打断，也不派生历史。
        guard RitualRule.isIdle(snapshot) else {
            manualDay = nil
            idleHistory = nil
            ritual.dismissRitual()
            return
        }
        let history = history(snapshot, now: now)
        let today = history.today
        // 跨日、完成收束或当天记录清空后，手动标记失效。入口刚写下的标记也在这里核对资格。
        if let marked = manualDay, marked != today || !RitualRule.allowsManualWrapUp(
            snapshot: snapshot, todayTotal: history.days[today]?.total ?? 0, now: now) {
            manualDay = nil
        }
        // 用户主动收束今天时，今天优先于昨天的补做。
        guard let day = manualDay ?? RitualRule.dueDay(snapshot: snapshot, history: history, now: now) else {
            ritual.dismissRitual()
            return
        }
        ritual.presentRitual(RitualSummary(snapshot: snapshot, history: history, day: day, now: now))
    }

    private func completeRitual(for day: CalendarDay) -> Bool {
        guard isRunning, interactive, !ritual.isPreviewing else { return false }
        // 旧工作区的面板不能把它的统计日写进新工作区。
        if reloadReplacedWorkspace() {
            refresh()
            return false
        }
        guard controller.perform({ try controller.completeRitual(for: day) }) else { return false }
        refresh()
        return true
    }

    // MARK: - 历史派生

    /// 空闲时历史不随时刻变化，事实没变就复用。存在开放片段时每次重新派生，不缓存。
    private func history(_ snapshot: WorkspaceSnapshot, now: Date) -> FocusHistory {
        guard RitualRule.isIdle(snapshot) else { return deriveHistory(snapshot, now) }
        let facts = HistoryFacts(sessions: snapshot.sessions, dailyGoal: snapshot.dailyGoal,
                                 dayStartHour: snapshot.dayStartHour,
                                 timeZoneIdentifier: snapshot.timeZoneIdentifier,
                                 today: DayBoundary(snapshot).day(containing: now))
        if let idleHistory, idleHistory.facts == facts { return idleHistory.history }
        let history = deriveHistory(snapshot, now)
        idleHistory = (facts, history)
        return history
    }
}
