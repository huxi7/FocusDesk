/**
 * [INPUT]: 依赖计时控制器、当日汇总、提醒值状态机、在场来源与菜单栏外壳。
 * [OUTPUT]: 只按分钟核对变化的账本条目。先保存再按在场投递提醒；确认计时动作；工作区替换后重建提醒状态。
 * [POS]: App 的副作用边界。规则留在 Domain，业务写入交回共享控制器；系统服务不互相调用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@MainActor
final class ReminderCoordinator {
    private struct PromptContext {
        let kind: ReminderKind
        let sessionID: UUID?
    }

    private let controller: SessionController
    private let presence: any PresenceSource
    private let presenter: any StatusPresenting
    private let ticker: MenuBarTicker
    private let interactive: Bool
    private var engine: ReminderEngine
    private var workspaceReplacementID: UUID
    private var isRunning = false
    private var generation = UUID()
    private var pendingArrivals: [ArrivalRecord] = []
    private var retryLedgerSave = false
    private var pendingPanel: ReminderPrompt?
    private var prompts: [UUID: PromptContext] = [:]
    private var initialArrivalDay: CalendarDay?

    init(controller: SessionController, presence: any PresenceSource,
         presenter: any StatusPresenting,
         ticker: MenuBarTicker, interactive: Bool = true) {
        self.controller = controller
        self.presence = presence
        self.presenter = presenter
        self.ticker = ticker
        self.interactive = interactive
        workspaceReplacementID = controller.workspace.replacementID
        let now = controller.now
        engine = ReminderEngine(now: now, current: presence.current)
        engine.restoreLedger(controller.snapshot.reminderLedger, snapshot: controller.snapshot, now: now,
                             focus: controller.workspace.focusTotals(at: now))
        if interactive {
            let boundary = DayBoundary(controller.snapshot)
            let day = boundary.day(containing: controller.now)
            if !controller.snapshot.reminderLedger.contains(where: { $0.day == day }),
               !controller.snapshot.hasArrival(in: boundary.interval(of: day)) {
                initialArrivalDay = day
            }
        }
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        generation = UUID()
        presence.onChange = { [weak self] event in
            guard let self, self.isRunning else { return }
            self.engine.receive(event)
            self.ticker.presence = event.state
            self.refresh()
        }
        presenter.onReminderAction = { [weak self] id, action in
            self?.handle(action, for: id)
        }
        observeChanges()
        if interactive { presence.start() }
        ticker.presence = presence.current.state
        refresh()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        generation = UUID()
        presence.stop()
        presence.onChange = nil
        presenter.onReminderAction = nil
        clearPrompts()
    }

    private func clearPrompts() {
        for id in prompts.keys {
            presenter.dismissReminder(id)
        }
        prompts.removeAll()
        pendingPanel = nil
    }

    /// 在场事件和用户动作立即求值；标签时钟负责低频定时求值。
    func refresh(forceCheckpoint: Bool = false, allowsDelivery: Bool = true) {
        guard isRunning else { return }
        reloadReplacedWorkspace()
        registerInitialArrival()
        deferPendingDeliveryWhileAway()
        let now = controller.now
        let output = engine.evaluate(snapshot: controller.snapshot, now: now,
                                     focus: now.timeIntervalSinceReferenceDate.isFinite ? controller.workspace.focusTotals(at: now) : nil)
        presenter.render(output.presentation)
        guard interactive else { return }
        pendingArrivals.append(contentsOf: output.arrivals)
        for id in output.withdrawIDs {
            if pendingPanel?.id == id { pendingPanel = nil }
            presenter.dismissReminder(id)
            prompts[id] = nil
        }
        if let prompt = output.panel {
            remember(prompt)
            pendingPanel = prompt
        }
        if retryLedgerSave || !pendingArrivals.isEmpty ||
            Self.needsCheckpoint(output.ledger, comparedTo: controller.snapshot.reminderLedger, force: forceCheckpoint) {
            retryLedgerSave = !controller.perform {
                try controller.saveReminderLedger(output.ledger, arrivals: pendingArrivals)
            }
            guard !retryLedgerSave else { return }
            pendingArrivals.removeAll()
        }
        if allowsDelivery { deliverPending() }
    }

    /// 导入成功后从新账本恢复；旧输出及首启资格不能写入被替换的工作区。
    @discardableResult
    private func reloadReplacedWorkspace() -> Bool {
        let replacementID = controller.workspace.replacementID
        guard replacementID != workspaceReplacementID else { return false }
        workspaceReplacementID = replacementID
        clearPrompts()
        pendingArrivals.removeAll()
        retryLedgerSave = false
        initialArrivalDay = nil
        let now = controller.now
        engine = ReminderEngine(now: now, current: presence.current)
        engine.restoreLedger(controller.snapshot.reminderLedger, snapshot: controller.snapshot, now: now,
                             focus: controller.workspace.focusTotals(at: now))
        return true
    }

    private func registerInitialArrival() {
        guard let day = initialArrivalDay else { return }
        guard DayBoundary(controller.snapshot).day(containing: controller.now) == day else {
            initialArrivalDay = nil
            return
        }
        guard presence.current.state == .present else { return }
        // 首启资格固定在进程启动时。尚未输入期间新建的空账本不消耗资格。
        engine.registerInitialArrival(snapshot: controller.snapshot, now: controller.now, allowExistingLedger: true)
        initialArrivalDay = nil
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

    /// 仅变化的条目需要折算到分钟。强制保存保留秒数。
    private static func needsCheckpoint(_ ledger: [ReminderDayLedger], comparedTo saved: [ReminderDayLedger],
                                        force: Bool) -> Bool {
        guard ledger != saved else { return false }
        guard !force, ledger.count == saved.count else { return true }
        return ledger.indices.contains { i in
            ledger[i] != saved[i] && minuteCheckpoint(ledger[i]) != minuteCheckpoint(saved[i])
        }
    }

    private static func minuteCheckpoint(_ entry: ReminderDayLedger) -> ReminderDayLedger {
        var result = entry
        if let seconds = entry.activeRound?.confirmedPresenceSeconds {
            result.activeRound?.confirmedPresenceSeconds = floor(seconds / 60) * 60
        }
        if let seconds = entry.wrapUpRound?.confirmedPresenceSeconds {
            result.wrapUpRound?.confirmedPresenceSeconds = floor(seconds / 60) * 60
        }
        if let seconds = entry.snoozedPresenceSeconds {
            result.snoozedPresenceSeconds = floor(seconds / 60) * 60
        }
        return result
    }

    private func remember(_ prompt: ReminderPrompt) {
        guard prompts[prompt.id] == nil else { return }
        prompts[prompt.id] = PromptContext(kind: prompt.kind, sessionID: controller.currentSession?.id)
    }

    /// 离场期间保留轮次，返回后按实时状态重建待呈现内容。
    private func deferPendingDeliveryWhileAway() {
        guard presence.current.state == .away, let pendingPanel else { return }
        engine.deferPanel(pendingPanel.id)
        self.pendingPanel = nil
    }

    private func deliverPending() {
        guard presence.current.state == .present, let prompt = pendingPanel else { return }
        if presenter.presentReminder(prompt) { pendingPanel = nil }
    }

    private func handle(_ action: ReminderAction, for id: UUID) {
        guard isRunning, interactive else { return }
        if reloadReplacedWorkspace() { refresh(); return }
        guard let context = prompts[id] else { return }
        switch action {
        case .resume, .end, .start:
            guard confirms(action, context: context) else { return }
        case .snooze, .dismiss:
            break
        }
        engine.handle(action: action, for: id, now: controller.now)
        refresh()
    }

    private func confirms(_ action: ReminderAction, context: PromptContext) -> Bool {
        switch action {
        case .resume:
            return controller.currentSession?.id == context.sessionID && controller.currentSession?.status == .running
        case .end:
            return controller.snapshot.sessions.contains { $0.id == context.sessionID && $0.status == .ended }
        case .start(let title):
            return context.kind == .start && controller.currentSession?.title == title
        default:
            return false
        }
    }
}
