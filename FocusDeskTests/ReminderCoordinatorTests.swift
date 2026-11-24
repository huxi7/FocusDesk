/**
 * [INPUT]: 依赖真实 ReminderCoordinator、可控时钟、内存存储和假的在场来源和浮窗宿主。
 * [OUTPUT]: 验证无点击逐秒刷新、先落盘后在场送达、失败重试与账本恢复。
 * [POS]: App 与 Domain 的集成验收；注入显示时钟，不装配 AppServices 或界面。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("提醒协调器", .serialized)
@MainActor
struct ReminderCoordinatorTests {
    @Test("暂停时钟无需点击逐秒推动菜单栏，不重复保存业务数据", arguments: [PresenceState.present, .away])
    func pausedTickerUpdatesWithoutInteraction(_ state: PresenceState) async throws {
        let rig = try CoordinatorRig(paused: true, state: state, interactive: false)
        rig.coordinator.start()
        rig.ticker.presence = state
        rig.ticker.start(controller: rig.controller)
        defer { rig.ticker.stop(); rig.coordinator.stop() }
        let saves = rig.store.saveAttempts
        for second in 1...3 {
            rig.clock.advance(1)
            let expected = String(format: "暂停 00:%02d", second)
            for _ in 0..<50 {
                if rig.presenter.rendered.last?.text.contains(expected) == true { break }
                try await Task.sleep(for: .milliseconds(40))
            }
            #expect(rig.presenter.rendered.last?.text.contains(expected) == true)
        }
        #expect(rig.store.saveAttempts == saves)
        let frozen = rig.ticker.now
        rig.ticker.stop()
        rig.clock.advance(10)
        try await Task.sleep(for: .milliseconds(1100))
        #expect(rig.ticker.now == frozen)
    }

    @Test("开工与暂停在设定时间直接弹窗，先保存轮次", arguments: [false, true])
    func remindersPersistBeforeDelivery(_ paused: Bool) throws {
        let rig = try CoordinatorRig(paused: paused)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        if !paused { rig.advance(minutes: 4) }
        #expect(rig.presenter.panels.isEmpty)
        rig.advance(minutes: 1)
        let panel = try #require(rig.presenter.panels.first)
        #expect(panel.prompt.kind == (paused ? .pause : .start))
        #expect(panel.snapshot.reminderLedger.first?.activeRound?.id == panel.prompt.id)
        #expect(panel.snapshot.reminderLedger.first?.activeRound?.level == .panel)
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    @Test("到达与浮窗在保存失败后留待重试", arguments: ["arrival", "panel"])
    func failedDeliveryCheckpointRetries(_ stage: String) throws {
        let rig = try CoordinatorRig(arrived: stage == "panel", state: stage == "arrival" ? .away : .present)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        if stage == "panel" { rig.advance(minutes: 4) }
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        if stage == "arrival" {
            rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .present))
            rig.advance(minutes: 5)
        } else { rig.advance(minutes: 1) }
        #expect(rig.controller.snapshot == before && rig.store.snapshot == before)
        #expect(rig.presenter.panels.isEmpty)
        #expect(rig.controller.errorMessage != nil)
        rig.store.failSaves = false
        rig.advance(minutes: 1)
        #expect(rig.presenter.panels.count == 1)
        #expect(rig.controller.snapshot.arrivals.count == 1)
        #expect(rig.controller.errorMessage == nil)
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    @Test("保存失败后离场不补发，回归时按原 ID 重算文案")
    func failedCheckpointWaitsForPresence() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 4)
        rig.store.failSaves = true
        rig.advance(minutes: 1)
        rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .away))
        rig.store.failSaves = false
        rig.advance(minutes: 20)
        #expect(rig.presenter.panels.isEmpty)
        let saved = try #require(rig.controller.snapshot.reminderLedger.first?.activeRound)
        #expect(saved.level == .panel)
        #expect(rig.store.snapshot == rig.controller.snapshot)
        #expect(rig.controller.errorMessage == nil)
        rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .present))
        let delivery = try #require(rig.presenter.panels.last)
        #expect(delivery.prompt.id == saved.id)
        #expect(delivery.prompt.title.contains("25分"))
        rig.coordinator.refresh()
        #expect(rig.presenter.panels.count == 1)
    }

    @Test("浮窗原计时按钮已提交后只确认，重复回报不再保存计时", arguments: ["start", "resume", "end"])
    func panelConfirmsAlreadyCommittedSessionAction(_ actionName: String) throws {
        let rig = try CoordinatorRig(paused: actionName != "start")
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: actionName == "start" ? 7 : 3)
        let prompt = try #require(rig.presenter.panels.first?.prompt)
        switch actionName {
        case "start": try rig.controller.start(title: "继续复习", categoryID: nil)
        case "resume": try rig.controller.resume()
        default: try rig.controller.end()
        }
        let sessions = rig.controller.snapshot.sessions
        let saves = rig.store.successfulSaves
        rig.presenter.onReminderAction?(prompt.id, sessionAction(actionName))
        #expect(rig.controller.snapshot.sessions == sessions)
        #expect(rig.store.successfulSaves <= saves + 1, "只允许确认账本的一次提交")
        #expect(rig.controller.snapshot.reminderLedger.first?.executedRounds == 1)
        let confirmed = rig.controller.snapshot
        let confirmedSaves = rig.store.successfulSaves
        rig.presenter.onReminderAction?(prompt.id, sessionAction(actionName))
        #expect(rig.controller.snapshot == confirmed && rig.store.successfulSaves == confirmedSaves)
    }

    @Test("过期暂停浮窗不能继续或结束新会话", arguments: ["resume", "end"])
    func expiredPausePanelCannotMutateNewSession(_ actionName: String) throws {
        let rig = try CoordinatorRig(paused: true)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 2)
        let old = try #require(rig.presenter.panels.first?.prompt)
        try rig.controller.end()
        try rig.controller.start(title: "新的事项", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.pause()
        rig.coordinator.refresh()
        let before = rig.controller.snapshot
        rig.presenter.onReminderAction?(old.id, sessionAction(actionName))
        #expect(rig.controller.snapshot == before)
        #expect(rig.controller.currentSession?.title == "新的事项")
        #expect(rig.controller.currentSession?.status == .paused)
    }

    @Test("收工只接受关闭，且不会改写计时记录")
    func wrapUpOnlyAcceptsDismiss() throws {
        let rig = try CoordinatorRig(now: testDate("2026-11-02T23:15:00Z"), wrapUp: true)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        let wrap = try #require(rig.presenter.panels.first?.prompt)
        #expect(wrap.kind == .wrapUp && wrap.actions.isEmpty && wrap.since == nil)
        let sessions = rig.controller.snapshot.sessions
        rig.presenter.onReminderAction?(wrap.id, .snooze)
        #expect(rig.presenter.dismissed.isEmpty)
        rig.presenter.onReminderAction?(wrap.id, wrap.closeAction)
        #expect(rig.presenter.dismissed.contains(wrap.id))
        #expect(rig.controller.snapshot.sessions == sessions && rig.controller.currentSession == nil)
        #expect(rig.controller.snapshot.reminderLedger.first?.ignoredRounds == 1)
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    @Test("隔离模式只更新菜单栏，不呈现主动浮窗或保存提醒")
    func noninteractiveModeOnlyRenders() throws {
        let rig = try CoordinatorRig(interactive: false, wrapUp: true)
        defer { rig.coordinator.stop() }
        let original = rig.controller.snapshot
        let attempts = rig.store.saveAttempts
        rig.coordinator.start()
        rig.advance(minutes: 10)
        rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .away))
        rig.presenter.onReminderAction?(UUID(), .dismiss)
        #expect(!rig.presenter.rendered.isEmpty)
        #expect(rig.store.saveAttempts == attempts && rig.controller.snapshot == original)
        #expect(rig.presence.starts == 0)
        #expect(rig.presenter.panels.isEmpty && rig.presenter.dismissed.isEmpty)
    }

    @Test("在场账本每分钟保存，退出强制检查点保存不足一分钟余数")
    func minuteCheckpointAndForcedRemainder() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        let saves = rig.store.successfulSaves
        for _ in 0..<59 { rig.clock.advance(1); rig.coordinator.refresh() }
        #expect(rig.store.successfulSaves == saves)
        rig.clock.advance(1)
        rig.coordinator.refresh()
        #expect(rig.store.successfulSaves == saves + 1)
        #expect(rig.controller.snapshot.reminderLedger.first?.activeRound?.confirmedPresenceSeconds == 60)
        for _ in 0..<17 { rig.clock.advance(1); rig.coordinator.refresh() }
        #expect(rig.store.successfulSaves == saves + 1)
        rig.coordinator.refresh(forceCheckpoint: true, allowsDelivery: false)
        #expect(rig.store.successfulSaves == saves + 2)
        #expect(rig.controller.snapshot.reminderLedger.first?.activeRound?.confirmedPresenceSeconds == 77)
        #expect(rig.presenter.panels.isEmpty)
    }

    @Test("退出求值保存到期提醒，允许呈现后沿用原 ID")
    func deliveryCanBeDeferredUntilAfterCheckpoint() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 4)
        rig.clock.advance(60)
        rig.coordinator.refresh(forceCheckpoint: true, allowsDelivery: false)
        let id = try #require(rig.controller.snapshot.reminderLedger.first?.activeRound?.id)
        #expect(rig.presenter.panels.isEmpty)
        rig.coordinator.refresh()
        #expect(rig.presenter.panels.first?.prompt.id == id)
        #expect(rig.presenter.panels.count == 1)
    }

    @Test("同日重启恢复已到期浮窗身份")
    func restartRestoresPanel() throws {
        let rig = try CoordinatorRig()
        rig.coordinator.start()
        rig.advance(minutes: 5)
        let first = try #require(rig.presenter.panels.first?.prompt)
        let saved = rig.controller.snapshot
        rig.coordinator.stop()
        let restarted = try CoordinatorRig(snapshot: saved, now: rig.clock.read().wall)
        defer { restarted.coordinator.stop() }
        restarted.coordinator.start()
        #expect(restarted.presenter.panels.first?.prompt.id == first.id)
        #expect(restarted.presenter.panels.count == 1)
    }

    @Test("运行中恢复备份撤回旧提醒，旧额度不会拦截新提醒")
    func replacingWorkspaceDiscardsOldReminder() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 5)
        let old = try #require(rig.presenter.panels.first?.prompt)
        var incoming = rig.controller.snapshot
        var ledger = ReminderDayLedger(day: DayBoundary(incoming).day(containing: rig.controller.now))
        ledger.notificationIDs = (0..<8).map { _ in UUID() }
        ledger.panelIDs = Array(ledger.notificationIDs.prefix(3))
        incoming.reminderLedger = [ledger]
        try rig.controller.replace(with: incoming)
        rig.coordinator.refresh()
        #expect(rig.presenter.dismissed.contains(old.id))
        rig.advance(minutes: 5)
        #expect(rig.presenter.panels.count == 2)
        #expect(rig.presenter.panels.last?.prompt.id != old.id)
        let restored = rig.controller.snapshot
        rig.presenter.onReminderAction?(old.id, .snooze)
        #expect(rig.controller.snapshot == restored && rig.controller.currentSession == nil)
    }

    @Test("恢复备份丢弃旧账本的待保存提醒，不向空工作区补写旧到达")
    func replacementDiscardsFailedCheckpoint() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 4)
        rig.store.failSaves = true
        rig.advance(minutes: 1)
        #expect(rig.controller.errorMessage != nil && rig.presenter.panels.isEmpty)
        rig.store.failSaves = false
        let incoming = WorkspaceSnapshot.empty(now: rig.controller.now, timeZone: TimeZone(secondsFromGMT: 0)!)
        try rig.controller.replace(with: incoming)
        rig.coordinator.refresh()
        rig.advance(minutes: 8)
        #expect(rig.controller.snapshot.arrivals.isEmpty)
        #expect(rig.controller.snapshot.reminderLedger.first?.activeRound == nil)
        #expect(rig.controller.snapshot.reminderLedger.first?.notificationIDs.isEmpty == true)
        #expect(rig.presenter.panels.isEmpty)
    }

    @Test("恢复备份收起旧收工提醒，旧浮窗回调不能改写导入的工作区")
    func replacementInvalidatesOldWrapUpPrompt() throws {
        let rig = try CoordinatorRig(now: testDate("2026-11-02T23:15:00Z"), wrapUp: true)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 1)
        let prompt = try #require(rig.presenter.panels.first?.prompt)
        #expect(prompt.kind == .wrapUp)
        let incoming = WorkspaceSnapshot.empty(now: rig.controller.now, timeZone: TimeZone(secondsFromGMT: 0)!)
        try rig.controller.replace(with: incoming)
        // 旧浮窗的回调先于观察刷新到达，也不能写进新的工作区。
        rig.presenter.onReminderAction?(prompt.id, .dismiss)
        #expect(rig.presenter.dismissed.contains(prompt.id))
        #expect(rig.controller.snapshot.sessions.isEmpty)
        #expect(rig.controller.snapshot.arrivals.isEmpty)
        #expect(rig.controller.snapshot.reminderLedger.allSatisfy { $0.ignoredRounds == 0 })
    }

    @Test("替换保存失败保留原提醒轮次和替换标识")
    func failedReplacementKeepsOriginalRound() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 6)
        let prompt = try #require(rig.presenter.panels.first?.prompt)
        let original = rig.controller.snapshot
        let replacementID = rig.controller.workspace.replacementID
        let incoming = WorkspaceSnapshot.empty(now: rig.controller.now, timeZone: TimeZone(secondsFromGMT: 0)!)
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { try rig.controller.replace(with: incoming) }
        #expect(rig.controller.snapshot == original)
        #expect(rig.controller.workspace.replacementID == replacementID)
        rig.store.failSaves = false
        rig.advance(minutes: 1)
        #expect(rig.presenter.panels.last?.prompt.id == prompt.id)
    }

    @Test("首启近似到达可靠保存，同日重启和连续跨日不重复登记")
    func initialArrivalIsOnlyRegisteredOnce() throws {
        let now = testDate("2026-11-02T10:00:00Z")
        let first = try CoordinatorRig(now: now, arrived: false)
        first.store.failSaves = true
        first.coordinator.start()
        #expect(first.controller.snapshot.arrivals.isEmpty)
        first.store.failSaves = false
        first.advance(minutes: 1)
        #expect(first.controller.snapshot.arrivals.first?.arrivedAt == now)
        let saved = first.controller.snapshot
        first.coordinator.stop()
        let restarted = try CoordinatorRig(snapshot: saved, now: first.clock.read().wall)
        defer { restarted.coordinator.stop() }
        restarted.coordinator.start()
        #expect(restarted.controller.snapshot.arrivals == saved.arrivals)
        let nextDay = testDate("2026-11-03T04:01:00Z")
        restarted.clock.advance(nextDay.timeIntervalSince(restarted.clock.read().wall))
        restarted.coordinator.refresh()
        #expect(restarted.controller.snapshot.arrivals == saved.arrivals)
        restarted.presence.emit(PresenceEvent(date: restarted.clock.read().wall, state: .away))
        restarted.clock.advance(10800)
        restarted.presence.emit(PresenceEvent(date: restarted.clock.read().wall, state: .present))
        #expect(restarted.controller.snapshot.arrivals.count == 2)
        #expect(restarted.controller.snapshot.arrivals.last?.arrivedAt == restarted.clock.read().wall)
    }

    @Test("初始离开短时返回仍登记首启到达，已提交空账本不取消资格")
    func initialAwayShortReturnStillRegistersArrival() throws {
        let now = testDate("2026-11-02T10:00:00Z")
        let rig = try CoordinatorRig(now: now, arrived: false, state: .away)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        #expect(rig.controller.snapshot.arrivals.isEmpty)
        #expect(!rig.controller.snapshot.reminderLedger.isEmpty)
        rig.clock.advance(60)
        rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .present))
        #expect(rig.controller.snapshot.arrivals.first?.arrivedAt == rig.clock.read().wall)
        rig.advance(minutes: 6)
        #expect(rig.presenter.panels.first?.prompt.kind == .start)
    }

    @Test("升级已有今日工作仍登记首启到达，允许暂停和收工提醒", arguments: [false, true])
    func existingWorkAllowsInitialArrivalAndReminders(_ wrapUp: Bool) throws {
        let now = testDate(wrapUp ? "2026-11-02T23:15:00Z" : "2026-11-02T10:00:00Z")
        let rig = try CoordinatorRig(now: now, paused: true, arrived: false, wrapUp: wrapUp)
        defer { rig.coordinator.stop() }
        let sessions = rig.controller.snapshot.sessions
        rig.coordinator.start()
        #expect(rig.controller.snapshot.arrivals.first?.arrivedAt == now)
        #expect(rig.controller.snapshot.sessions == sessions)
        if !wrapUp { rig.advance(minutes: 1) }
        #expect(rig.presenter.panels.first?.prompt.kind == (wrapUp ? .wrapUp : .pause))
    }

    @Test("日常浮窗挡住主动提醒时保留原轮次，关掉后再呈现")
    func ordinaryPanelDefersActiveReminder() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.presenter.isBlocked = true
        rig.coordinator.start()
        rig.advance(minutes: 5)
        let id = try #require(rig.controller.snapshot.reminderLedger.first?.activeRound?.id)
        #expect(rig.presenter.panels.isEmpty)
        rig.presenter.isBlocked = false
        rig.coordinator.refresh()
        #expect(rig.presenter.panels.first?.prompt.id == id)
        #expect(rig.presenter.panels.count == 1)
    }

    @Test("系统历史失真事件保留已确认秒数，不制造新的到达")
    func historyResetPreservesConfirmedPresence() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 2)
        let arrivals = rig.controller.snapshot.arrivals
        rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .present, resetsHistory: true))
        #expect(rig.controller.snapshot.arrivals == arrivals)
        #expect(rig.controller.snapshot.reminderLedger.first?.activeRound?.confirmedPresenceSeconds == 120)
        rig.advance(minutes: 1)
        #expect(rig.controller.snapshot.reminderLedger.first?.activeRound?.confirmedPresenceSeconds == 180)
    }

    private func sessionAction(_ name: String) -> ReminderAction {
        switch name {
        case "start": .start(title: "继续复习")
        case "resume": .resume
        default: .end
        }
    }
}

@MainActor
private final class CoordinatorRig {
    let clock: TestClock
    let store: MemorySessionStore
    let controller: SessionController
    let presence: CoordinatorPresence
    let presenter: CoordinatorPresenter
    let coordinator: ReminderCoordinator
    let ticker = MenuBarTicker()

    init(snapshot: WorkspaceSnapshot? = nil, now: Date = testDate("2026-11-02T10:00:00Z"),
         paused: Bool = false, arrived: Bool = true, state: PresenceState = .present,
         interactive: Bool = true, wrapUp: Bool = false) throws {
        clock = TestClock(now: now)
        var initial = snapshot ?? WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        if snapshot == nil {
            initial.reminderPreferences.startReminderMinutes = 5
            initial.reminderPreferences.pauseReminderMinutes = 1
            initial.reminderPreferences.wrapUpEnabled = wrapUp
            initial.reminderPreferences.paceColorEnabled = false
            let day = DayBoundary(initial).day(containing: now)
            if arrived { initial.arrivals = [ArrivalRecord(day: day, arrivedAt: now)] }
            // 开工建议只取最近记录：种一条昨天的同名记录，不计入今日专注。
            initial.sessions = [endedSession(title: "继续复习", start: now.addingTimeInterval(-86400),
                                             end: now.addingTimeInterval(-86100))]
            if paused {
                var session = endedSession(title: "原事项", start: now.addingTimeInterval(-60), end: now)
                session.status = .paused
                session.endedAt = nil
                initial.sessions = [session]
                initial.recovery = RecoveryRecord(sessionID: session.id, lastConfirmedAt: now, cleanExit: true)
            }
        }
        store = MemorySessionStore(snapshot: initial)
        controller = try SessionController(store: store, clock: clock)
        presence = CoordinatorPresence(current: PresenceEvent(date: state == .away ? now.addingTimeInterval(-10800) : now, state: state))
        presenter = CoordinatorPresenter(store: store)
        coordinator = ReminderCoordinator(controller: controller, presence: presence,
            presenter: presenter, ticker: ticker, interactive: interactive)
    }

    func advance(minutes: Int) {
        for _ in 0..<minutes { clock.advance(60); coordinator.refresh() }
    }
}

@MainActor
private final class CoordinatorPresence: PresenceSource {
    var current: PresenceEvent
    var onChange: ((PresenceEvent) -> Void)?
    var starts = 0
    var stops = 0
    init(current: PresenceEvent) { self.current = current }
    func start() { starts += 1 }
    func stop() { stops += 1 }
    func emit(_ event: PresenceEvent) { current = event; onChange?(event) }
}

private struct CoordinatorDelivery {
    let prompt: ReminderPrompt
    let snapshot: WorkspaceSnapshot
}

@MainActor
private final class CoordinatorPresenter: StatusPresenting {
    private let store: MemorySessionStore
    var onReminderAction: ((UUID, ReminderAction) -> Void)?
    var rendered: [MenuBarPresentation] = []
    var panels: [CoordinatorDelivery] = []
    var dismissed: [UUID] = []
    var isBlocked = false
    init(store: MemorySessionStore) { self.store = store }
    func render(_ presentation: MenuBarPresentation) { rendered.append(presentation) }
    func presentReminder(_ prompt: ReminderPrompt) -> Bool {
        guard !isBlocked else { return false }
        panels.append(CoordinatorDelivery(prompt: prompt, snapshot: store.snapshot))
        return true
    }
    func dismissReminder(_ id: UUID) { dismissed.append(id) }
}
