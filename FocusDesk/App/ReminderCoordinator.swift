/**
 * [INPUT]: 依赖计时控制器、提醒值状态机、在场来源、通知通道与菜单栏外壳。
 * [OUTPUT]: 先保存再按在场投递提醒；确认计时动作；工作区替换后重建提醒状态。
 * [POS]: App 的副作用边界。规则留在 Domain，业务写入交回共享控制器；系统服务不互相调用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@MainActor
final class ReminderCoordinator {
    private struct PromptContext {
        var prompt: ReminderPrompt
        let day: CalendarDay
        let sessionID: UUID?
    }

    private enum ActionSource { case notification, panel }

    private let controller: SessionController
    private let presence: any PresenceSource
    private let notifications: any ReminderNotifying
    private let presenter: any StatusPresenting
    private let ticker: MenuBarTicker
    private let interactive: Bool
    private var engine: ReminderEngine
    private var workspaceReplacementID: UUID
    private var isRunning = false
    private var generation = UUID()
    private var pendingArrivals: [ArrivalRecord] = []
    private var pendingLedger: [ReminderDayLedger]?
    private var pendingLedgerFingerprint: [ReminderDayLedger]?
    private var pendingNotifications: [UUID: ReminderPrompt] = [:]
    private var pendingPanel: ReminderPrompt?
    private var prompts: [UUID: PromptContext] = [:]
    private var writingContext: PromptContext?
    private var initialArrivalDay: CalendarDay?

    init(controller: SessionController, presence: any PresenceSource,
         notifications: any ReminderNotifying, presenter: any StatusPresenting,
         ticker: MenuBarTicker, interactive: Bool = true) {
        self.controller = controller
        self.presence = presence
        self.notifications = notifications
        self.presenter = presenter
        self.ticker = ticker
        self.interactive = interactive
        workspaceReplacementID = controller.workspace.replacementID
        engine = ReminderEngine(now: controller.now, current: presence.current)
        engine.restoreLedger(controller.snapshot.reminderLedger, snapshot: controller.snapshot, now: controller.now)
        if interactive {
            let boundary = DayBoundary(controller.snapshot)
            let day = boundary.day(containing: controller.now)
            if !controller.snapshot.reminderLedger.contains(where: { $0.day == day }),
               !controller.snapshot.arrivals.contains(where: { boundary.day(containing: $0.arrivedAt) == day }) {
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
        notifications.onAction = { [weak self] id, action in
            self?.handle(action, for: id, source: .notification)
        }
        presenter.onReminderAction = { [weak self] id, action in
            self?.handle(action, for: id, source: .panel)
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
        notifications.onAction = nil
        presenter.onReminderAction = nil
        clearPrompts()
    }

    private func clearPrompts() {
        for id in prompts.keys {
            notifications.withdraw(id)
            presenter.dismissReminder(id)
        }
        prompts.removeAll()
        pendingNotifications.removeAll()
        pendingPanel = nil
        writingContext = nil
    }

    /// 在场事件和用户动作立即求值；标签时钟负责低频定时求值。
    func refresh(forceCheckpoint: Bool = false, allowsDelivery: Bool = true) {
        guard isRunning else { return }
        reloadReplacedWorkspace()
        registerInitialArrival()
        deferPendingDeliveryWhileAway()
        let output = engine.evaluate(snapshot: controller.snapshot, now: controller.now,
                                     notificationsAvailable: interactive && notifications.isAvailable)
        presenter.render(output.presentation)
        guard interactive else { return }
        pendingArrivals.append(contentsOf: output.arrivals)
        for id in output.withdrawIDs {
            pendingNotifications[id] = nil
            if pendingPanel?.id == id { pendingPanel = nil }
            notifications.withdraw(id)
            // 用户已经主动输入时，收工和日界不收走这份草稿。
            if writingContext?.prompt.id != id {
                presenter.dismissReminder(id)
                prompts[id] = nil
            }
        }
        for prompt in output.notifications {
            remember(prompt)
            pendingNotifications[prompt.id] = prompt
        }
        if let prompt = output.panel {
            remember(prompt)
            pendingPanel = prompt
        }
        pendingLedger = output.ledger
        let fingerprint = Self.minuteCheckpoint(output.ledger)
        let committed = Self.minuteCheckpoint(controller.snapshot.reminderLedger)
        let needsSave = fingerprint != committed || pendingLedgerFingerprint != nil
            || !pendingArrivals.isEmpty || (forceCheckpoint && output.ledger != controller.snapshot.reminderLedger)
        guard !needsSave || savePendingLedger(fingerprint: fingerprint) else { return }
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
        pendingLedger = nil
        pendingLedgerFingerprint = nil
        initialArrivalDay = nil
        engine = ReminderEngine(now: controller.now, current: presence.current)
        engine.restoreLedger(controller.snapshot.reminderLedger, snapshot: controller.snapshot, now: controller.now)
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

    private func savePendingLedger(fingerprint: [ReminderDayLedger]) -> Bool {
        guard let pendingLedger else { return true }
        pendingLedgerFingerprint = fingerprint
        guard controller.perform({
            try controller.saveReminderLedger(pendingLedger, arrivals: pendingArrivals)
        }) else { return false }
        pendingLedgerFingerprint = nil
        pendingArrivals.removeAll()
        return true
    }

    /// 在场累计只按分钟落盘；级别、动作和额度变化立即保存。
    private static func minuteCheckpoint(_ ledger: [ReminderDayLedger]) -> [ReminderDayLedger] {
        ledger.map { entry in
            var result = entry
            if var round = result.activeRound {
                round.confirmedPresenceSeconds = floor(round.confirmedPresenceSeconds / 60) * 60
                result.activeRound = round
            }
            if var round = result.wrapUpRound {
                round.confirmedPresenceSeconds = floor(round.confirmedPresenceSeconds / 60) * 60
                result.wrapUpRound = round
            }
            if let seconds = result.snoozedPresenceSeconds {
                result.snoozedPresenceSeconds = floor(seconds / 60) * 60
            }
            return result
        }
    }

    private func remember(_ prompt: ReminderPrompt) {
        if var existing = prompts[prompt.id] {
            existing.prompt = prompt
            prompts[prompt.id] = existing
        } else {
            prompts[prompt.id] = PromptContext(prompt: prompt,
                day: DayBoundary(controller.snapshot).day(containing: controller.now),
                sessionID: controller.currentSession?.id)
        }
    }

    /// 离场后释放尚未投递的内容。保留额度，返回时由引擎重算实际经过时间。
    private func deferPendingDeliveryWhileAway() {
        guard presence.current.state == .away else { return }
        for id in pendingNotifications.keys { engine.deliveryFailed(for: id, level: .notification) }
        if let pendingPanel { engine.deliveryFailed(for: pendingPanel.id, level: .panel) }
        pendingNotifications.removeAll()
        pendingPanel = nil
    }

    private func deliverPending() {
        guard presence.current.state == .present else { return }
        for prompt in pendingNotifications.values { notifications.deliver(prompt) }
        pendingNotifications.removeAll()
        if writingContext == nil, let prompt = pendingPanel {
            presenter.presentReminder(prompt)
            pendingPanel = nil
        }
    }

    /// 系统拒绝提交后只撤销投递标记，下一次低频求值再重试。
    func notificationDeliveryFailed(_ id: UUID) {
        guard isRunning, prompts[id] != nil else { return }
        engine.deliveryFailed(for: id, level: .notification)
    }

    private func handle(_ action: ReminderAction, for id: UUID, source: ActionSource) {
        guard isRunning, interactive else { return }
        if reloadReplacedWorkspace() { refresh(); return }
        // 系统通知可能来自旧状态，先撤回已经失效的提醒。
        // 浮窗的原计时按钮已经提交，必须先确认动作再读新快照。
        if source == .notification { refresh() }
        guard let context = writingContext?.prompt.id == id ? writingContext : prompts[id] else { return }

        switch action {
        case .resume, .end, .start:
            let succeeded = source == .panel
                ? confirms(action, context: context)
                : performSessionAction(action, context: context)
            guard succeeded else {
                presenter.presentReminder(context.prompt)
                return
            }
            engine.handle(action: action, for: id, now: controller.now)
        case .snooze:
            guard context.prompt.kind == .start else { return }
            engine.handle(action: action, for: id, now: controller.now)
        case .dismiss:
            engine.handle(action: action, for: id, now: controller.now)
            if writingContext?.prompt.id == id { writingContext = nil }
            notifications.withdraw(id)
            presenter.dismissReminder(id)
            prompts[id] = nil
        case .open:
            presenter.openPanel()
        case .writeNextFirstTask:
            guard context.prompt.kind == .wrapUp else { return }
            if let writingContext, writingContext.prompt.id != id {
                presenter.beginNextFirstTask(writingContext.prompt)
                return
            }
            writingContext = context
            if source == .notification { presenter.beginNextFirstTask(context.prompt) }
        case .saveNextFirstTask(let title):
            guard context.prompt.kind == .wrapUp,
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            guard controller.perform({
                try controller.saveNextFirstTask(title, for: context.day.adding(days: 1))
            }) else { return }
            engine.handle(action: action, for: id, now: controller.now)
            writingContext = nil
            notifications.withdraw(id)
            presenter.dismissReminder(id)
            prompts[id] = nil
        }
        refresh()
    }

    private func performSessionAction(_ action: ReminderAction, context: PromptContext) -> Bool {
        guard context.prompt.actions.contains(action) else { return false }
        return controller.perform {
            switch action {
            case .resume:
                guard controller.currentSession?.id == context.sessionID,
                      controller.currentSession?.status == .paused else { throw FocusDeskError.noActiveSession }
                try controller.resume()
            case .end:
                guard controller.currentSession?.id == context.sessionID,
                      controller.currentSession?.status == .paused else { throw FocusDeskError.noActiveSession }
                try controller.end()
            case .start(let title):
                let recent = controller.snapshot.sessions.filter { $0.title == title }.max {
                    ($0.segments.map(\.startedAt).max() ?? $0.createdAt)
                        < ($1.segments.map(\.startedAt).max() ?? $1.createdAt)
                }
                let category = controller.snapshot.categories.first { $0.id == recent?.categoryID && !$0.isArchived }?.id
                try controller.start(title: title, categoryID: category)
            default: break
            }
        }
    }

    private func confirms(_ action: ReminderAction, context: PromptContext) -> Bool {
        switch action {
        case .resume:
            return controller.currentSession?.id == context.sessionID && controller.currentSession?.status == .running
        case .end:
            return controller.snapshot.sessions.contains { $0.id == context.sessionID && $0.status == .ended }
        case .start(let title):
            return context.prompt.kind == .start && controller.currentSession?.title == title
        default:
            return false
        }
    }
}
