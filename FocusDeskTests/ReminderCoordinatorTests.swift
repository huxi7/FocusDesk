/**
 * [INPUT]: 依赖真实 ReminderCoordinator、可控时钟、内存存储和假的在场、通知、浮窗通道。
 * [OUTPUT]: 验证无点击逐秒刷新、先落盘后在场送达、失败重试与账本恢复。
 * [POS]: App 与 Domain 的集成验收；注入显示时钟，不装配 AppServices、界面或系统授权。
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

    @Test("在场开工和暂停三级经协调器推进，通知与浮窗先有落盘账本", arguments: [false, true])
    func escalatingRemindersPersistBeforeDelivery(_ paused: Bool) throws {
        let rig = try CoordinatorRig(paused: paused)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: paused ? 1 : 5)
        #expect(rig.notifications.delivered.isEmpty && rig.presenter.panels.isEmpty)
        #expect(rig.controller.snapshot.reminderLedger.first?.activeRound?.level == .menuBar)
        rig.advance(minutes: 1)
        let notification = try #require(rig.notifications.delivered.first)
        #expect(notification.prompt.kind == (paused ? .pause : .start))
        #expect(notification.prompt.level == .notification)
        #expect(notification.snapshot.reminderLedger.first?.notificationIDs.contains(notification.prompt.id) == true)
        #expect(notification.snapshot.reminderLedger.first?.activeRound?.notificationAttempted == true)
        rig.advance(minutes: 1)
        let panel = try #require(rig.presenter.panels.first)
        #expect(panel.prompt.id == notification.prompt.id && panel.prompt.level == .panel)
        #expect(panel.snapshot.reminderLedger.first?.panelIDs.contains(panel.prompt.id) == true)
        #expect(panel.snapshot.reminderLedger.first?.activeRound?.panelAttempted == true)
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    @Test("到达、通知和浮窗保存失败均留待下一分钟重试", arguments: ["arrival", "notification", "panel"])
    func failedDeliveryCheckpointRetries(_ stage: String) throws {
        let rig = try CoordinatorRig(arrived: stage != "arrival", state: stage == "arrival" ? .away : .present)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        if stage == "notification" { rig.advance(minutes: 5) }
        if stage == "panel" { rig.advance(minutes: 6) }
        let before = rig.controller.snapshot
        let notifications = rig.notifications.delivered.count
        let panels = rig.presenter.panels.count
        rig.store.failSaves = true
        if stage == "arrival" {
            rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .present))
            rig.advance(minutes: 6)
        } else { rig.advance(minutes: 1) }
        #expect(rig.controller.snapshot == before && rig.store.snapshot == before)
        #expect(rig.notifications.delivered.count == notifications)
        #expect(rig.presenter.panels.count == panels)
        #expect(rig.controller.errorMessage != nil)
        rig.store.failSaves = false
        rig.advance(minutes: 1)
        #expect(rig.notifications.delivered.count == 1)
        #expect(rig.presenter.panels.count == 1)
        #expect(rig.controller.snapshot.arrivals.count == 1)
        #expect(rig.controller.snapshot.reminderLedger.first?.notificationIDs.count == 1)
        #expect(rig.controller.snapshot.reminderLedger.first?.panelIDs.count == 1)
        #expect(rig.controller.errorMessage == nil)
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    @Test("保存失败后离场不补发，返回重算文案且沿用额度", arguments: ["notification", "panel"])
    func failedCheckpointWaitsForPresence(_ stage: String) throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: stage == "notification" ? 5 : 6)
        let notificationCount = rig.notifications.delivered.count
        let panelCount = rig.presenter.panels.count
        rig.store.failSaves = true
        rig.advance(minutes: 1)
        rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .away))
        rig.store.failSaves = false
        rig.advance(minutes: 20)
        #expect(rig.notifications.delivered.count == notificationCount)
        #expect(rig.presenter.panels.count == panelCount)
        let saved = try #require(rig.controller.snapshot.reminderLedger.first)
        let id = try #require(saved.activeRound?.id)
        #expect(saved.notificationIDs == [id])
        #expect(saved.panelIDs == (stage == "panel" ? [id] : []))
        #expect(rig.store.snapshot == rig.controller.snapshot)
        #expect(rig.controller.errorMessage == nil)

        rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .present))
        let delivery = try #require(stage == "notification"
            ? rig.notifications.delivered.last : rig.presenter.panels.last)
        #expect(delivery.prompt.id == id)
        #expect(delivery.prompt.title.contains(stage == "notification" ? "26分" : "27分"))
        #expect(rig.notifications.delivered.count == notificationCount + (stage == "notification" ? 1 : 0))
        #expect(rig.presenter.panels.count == panelCount + (stage == "panel" ? 1 : 0))
        #expect(delivery.snapshot.reminderLedger.first?.notificationIDs == saved.notificationIDs)
        #expect(delivery.snapshot.reminderLedger.first?.panelIDs == saved.panelIDs)
        rig.coordinator.refresh()
        #expect(rig.notifications.delivered.count == notificationCount + (stage == "notification" ? 1 : 0))
        #expect(rig.presenter.panels.count == panelCount + (stage == "panel" ? 1 : 0))
    }

    @Test("通知的开始、继续、结束只执行一次", arguments: ["start", "resume", "end"])
    func notificationSessionActionsAreIdempotent(_ actionName: String) throws {
        let rig = try CoordinatorRig(paused: actionName != "start")
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: actionName == "start" ? 6 : 2)
        let prompt = try #require(rig.notifications.delivered.first?.prompt)
        let action = sessionAction(actionName)
        #expect(prompt.actions.contains(action))
        rig.notifications.onAction?(prompt.id, action)
        let after = rig.controller.snapshot
        let saves = rig.store.successfulSaves
        rig.notifications.onAction?(prompt.id, action)
        #expect(rig.controller.snapshot == after && rig.store.successfulSaves == saves)
        #expect(after.reminderLedger.first?.executedRounds == 1)
        if actionName == "end" {
            #expect(rig.controller.currentSession == nil && after.sessions.first?.status == .ended)
        } else {
            #expect(rig.controller.currentSession?.status == .running)
            #expect(rig.controller.currentSession?.segments.count == (actionName == "start" ? 1 : 2))
            #expect(after.sessions.count == 1)
        }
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

    @Test("过期暂停通知不能继续或结束新会话", arguments: ["resume", "end"])
    func expiredPauseNotificationCannotMutateNewSession(_ actionName: String) throws {
        let rig = try CoordinatorRig(paused: true)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 2)
        let old = try #require(rig.notifications.delivered.first?.prompt)
        try rig.controller.end()
        try rig.controller.start(title: "新的事项", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.pause()
        rig.coordinator.refresh()
        let before = rig.controller.snapshot
        rig.notifications.onAction?(old.id, sessionAction(actionName))
        #expect(rig.controller.snapshot == before)
        #expect(rig.controller.currentSession?.title == "新的事项")
        #expect(rig.controller.currentSession?.status == .paused)
    }

    @Test("通知计时动作保存失败打开原提醒，原按钮重试成功", arguments: ["start", "resume", "end"])
    func failedNotificationActionKeepsOriginalPanel(_ actionName: String) throws {
        let rig = try CoordinatorRig(paused: actionName != "start")
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: actionName == "start" ? 6 : 2)
        let prompt = try #require(rig.notifications.delivered.first?.prompt)
        let original = rig.controller.snapshot
        rig.store.failSaves = true
        rig.notifications.onAction?(prompt.id, sessionAction(actionName))
        #expect(rig.controller.snapshot == original && rig.store.snapshot == original)
        #expect(rig.presenter.panels.last?.prompt.id == prompt.id)
        #expect(rig.controller.errorMessage != nil)
        rig.store.failSaves = false
        switch actionName {
        case "start": try rig.controller.start(title: "继续复习", categoryID: nil)
        case "resume": try rig.controller.resume()
        default: try rig.controller.end()
        }
        rig.presenter.onReminderAction?(prompt.id, sessionAction(actionName))
        #expect(rig.controller.snapshot != original)
        #expect(rig.controller.snapshot.reminderLedger.first?.executedRounds == 1)
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    @Test("明日输入固定原统计日的明天，跨收工和日界后保存或关闭恢复被挡浮窗", arguments: [false, true])
    func writingSurvivesCutoffAndDayBoundary(_ close: Bool) throws {
        let rig = try CoordinatorRig(now: testDate("2026-11-02T23:00:00Z"), wrapUp: true)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 1)
        let wrap = try #require(rig.notifications.delivered.first?.prompt)
        #expect(wrap.kind == .wrapUp)
        rig.notifications.onAction?(wrap.id, .writeNextFirstTask)
        #expect(rig.presenter.writing.last?.id == wrap.id)
        let originalDay = DayBoundary(rig.controller.snapshot).day(containing: rig.controller.now)
        let nextMorning = testDate("2026-11-03T04:01:00Z")
        rig.clock.advance(nextMorning.timeIntervalSince(rig.clock.read().wall))
        rig.coordinator.refresh()
        #expect(!rig.presenter.dismissed.contains(wrap.id))
        try rig.controller.recordArrival(ArrivalRecord(day: originalDay.adding(days: 1), arrivedAt: nextMorning))
        rig.coordinator.refresh()
        rig.advance(minutes: 6)
        let next = try #require(rig.notifications.delivered.last?.prompt)
        #expect(next.kind == .start && next.id != wrap.id)
        // 关闭另一轮通知不能收走仍在输入的旧收工草稿。
        rig.notifications.onAction?(next.id, .dismiss)
        #expect(!rig.presenter.dismissed.contains(wrap.id))
        try rig.controller.start(title: "早晨事项", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.pause()
        rig.coordinator.refresh()
        rig.advance(minutes: 3)
        let blocked = try #require(rig.notifications.delivered.last?.prompt)
        #expect(blocked.kind == .pause)
        #expect(!rig.presenter.panels.contains { $0.prompt.id == blocked.id })
        if close { rig.presenter.onReminderAction?(wrap.id, .dismiss) }
        else {
            let before = rig.controller.snapshot
            rig.store.failSaves = true
            rig.presenter.onReminderAction?(wrap.id, .saveNextFirstTask(title: "明日复习"))
            #expect(rig.controller.snapshot == before)
            #expect(!rig.presenter.dismissed.contains(wrap.id))
            #expect(!rig.presenter.panels.contains { $0.prompt.id == blocked.id })
            rig.store.failSaves = false
            rig.presenter.onReminderAction?(wrap.id, .saveNextFirstTask(title: "  明日复习  "))
            #expect(rig.controller.snapshot.nextFirstTask == NextFirstTask(day: originalDay.adding(days: 1), title: "明日复习"))
        }
        #expect(rig.presenter.panels.last?.prompt.id == blocked.id)
        #expect(rig.presenter.dismissed.contains(wrap.id))
    }

    @Test("隔离模式只呈现，不提交、启动系统来源或接触通知授权")
    func noninteractiveModeOnlyRenders() throws {
        let rig = try CoordinatorRig(interactive: false, wrapUp: true)
        defer { rig.coordinator.stop() }
        let original = rig.controller.snapshot
        let attempts = rig.store.saveAttempts
        rig.coordinator.start()
        rig.advance(minutes: 10)
        rig.presence.emit(PresenceEvent(date: rig.clock.read().wall, state: .away))
        rig.notifications.onAction?(UUID(), .start(title: "不应开始"))
        rig.presenter.onReminderAction?(UUID(), .saveNextFirstTask(title: "不应保存"))
        #expect(!rig.presenter.rendered.isEmpty)
        #expect(rig.store.saveAttempts == attempts && rig.controller.snapshot == original)
        #expect(rig.presence.starts == 0 && rig.notifications.availabilityReads == 0)
        #expect(rig.notifications.delivered.isEmpty && rig.notifications.withdrawn.isEmpty)
        #expect(rig.presenter.panels.isEmpty && rig.presenter.writing.isEmpty && rig.presenter.opened == 0)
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
        #expect(rig.notifications.delivered.isEmpty && rig.presenter.panels.isEmpty)
    }

    @Test("退出求值保存升级账本但不送达，允许送达后沿用原提醒")
    func deliveryCanBeDeferredUntilAfterCheckpoint() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 5)
        rig.clock.advance(60)
        rig.coordinator.refresh(forceCheckpoint: true, allowsDelivery: false)
        let id = try #require(rig.controller.snapshot.reminderLedger.first?.notificationIDs.first)
        #expect(rig.notifications.delivered.isEmpty)
        rig.coordinator.refresh()
        #expect(rig.notifications.delivered.first?.prompt.id == id)
        #expect(rig.controller.snapshot.reminderLedger.first?.notificationIDs.count == 1)
    }

    @Test("同日重启保留额度和轮次，二级不重复送达")
    func restartRetainsQuotaWithoutRedeliveringNotification() throws {
        let rig = try CoordinatorRig()
        rig.coordinator.start()
        rig.advance(minutes: 6)
        let first = try #require(rig.notifications.delivered.first?.prompt)
        let saved = rig.controller.snapshot
        rig.coordinator.stop()
        let restarted = try CoordinatorRig(snapshot: saved, now: rig.clock.read().wall)
        defer { restarted.coordinator.stop() }
        restarted.coordinator.start()
        #expect(restarted.notifications.delivered.isEmpty)
        restarted.advance(minutes: 1)
        #expect(restarted.notifications.delivered.isEmpty)
        #expect(restarted.presenter.panels.last?.prompt.id == first.id)
        #expect(restarted.controller.snapshot.reminderLedger.first?.notificationIDs == saved.reminderLedger.first?.notificationIDs)
        #expect(restarted.controller.snapshot.reminderLedger.first?.panelIDs.count == 1)
    }

    @Test("同日重启保留八次通知、三次浮窗上限和已忽略开工状态")
    func restartRetainsDailyLimitsAndDismissal() throws {
        let now = testDate("2026-11-02T10:00:00Z")
        let seed = try CoordinatorRig(now: now)
        var snapshot = seed.controller.snapshot
        var ledger = ReminderDayLedger(day: DayBoundary(snapshot).day(containing: now))
        ledger.notificationIDs = (0..<8).map { _ in UUID() }
        ledger.panelIDs = (0..<3).map { _ in UUID() }
        snapshot.reminderLedger = [ledger]
        let limited = try CoordinatorRig(snapshot: snapshot, now: now)
        limited.coordinator.start()
        limited.advance(minutes: 8)
        #expect(limited.notifications.delivered.isEmpty && limited.presenter.panels.isEmpty)
        #expect(Set(limited.controller.snapshot.reminderLedger.first?.notificationIDs ?? []) == Set(ledger.notificationIDs))
        #expect(Set(limited.controller.snapshot.reminderLedger.first?.panelIDs ?? []) == Set(ledger.panelIDs))
        limited.coordinator.stop()
        ledger.startDismissed = true
        ledger.ignoredRounds = 1
        ledger.activeRound = nil
        snapshot.reminderLedger = [ledger]
        let dismissed = try CoordinatorRig(snapshot: snapshot, now: now)
        defer { dismissed.coordinator.stop() }
        dismissed.coordinator.start()
        dismissed.advance(minutes: 8)
        #expect(dismissed.controller.snapshot.reminderLedger.first?.activeRound == nil)
        #expect(dismissed.controller.snapshot.reminderLedger.first?.startDismissed == true)
        #expect(dismissed.notifications.delivered.isEmpty && dismissed.presenter.panels.isEmpty)
    }

    @Test("运行中恢复备份沿用导入额度，撤回旧提醒和旧按钮")
    func replacingWorkspaceRestoresImportedLimits() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 7)
        let old = try #require(rig.notifications.delivered.first?.prompt)
        let replacementID = rig.controller.workspace.replacementID
        var incoming = rig.controller.snapshot
        var ledger = ReminderDayLedger(day: DayBoundary(incoming).day(containing: rig.controller.now))
        ledger.notificationIDs = (0..<8).map { _ in UUID() }
        ledger.panelIDs = Array(ledger.notificationIDs.prefix(3))
        incoming.reminderLedger = [ledger]
        try rig.controller.replace(with: incoming)
        rig.coordinator.refresh()
        #expect(rig.controller.workspace.replacementID != replacementID)
        #expect(rig.notifications.withdrawn.contains(old.id))
        #expect(rig.presenter.dismissed.contains(old.id))
        rig.advance(minutes: 8)
        #expect(rig.notifications.delivered.count == 1 && rig.presenter.panels.count == 1)
        #expect(Set(rig.controller.snapshot.reminderLedger.first?.notificationIDs ?? []) == Set(ledger.notificationIDs))
        #expect(Set(rig.controller.snapshot.reminderLedger.first?.panelIDs ?? []) == Set(ledger.panelIDs))
        let restored = rig.controller.snapshot
        rig.notifications.onAction?(old.id, .start(title: "继续复习"))
        #expect(rig.controller.snapshot == restored && rig.controller.currentSession == nil)
    }

    @Test("恢复备份丢弃旧账本的待保存提醒，不向空工作区补写旧到达")
    func replacementDiscardsFailedCheckpoint() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 5)
        rig.store.failSaves = true
        rig.advance(minutes: 1)
        #expect(rig.controller.errorMessage != nil && rig.notifications.delivered.isEmpty)
        rig.store.failSaves = false
        let incoming = WorkspaceSnapshot.empty(now: rig.controller.now, timeZone: TimeZone(secondsFromGMT: 0)!)
        try rig.controller.replace(with: incoming)
        rig.coordinator.refresh()
        rig.advance(minutes: 8)
        #expect(rig.controller.snapshot.arrivals.isEmpty)
        #expect(rig.controller.snapshot.reminderLedger.first?.activeRound == nil)
        #expect(rig.controller.snapshot.reminderLedger.first?.notificationIDs.isEmpty == true)
        #expect(rig.notifications.delivered.isEmpty && rig.presenter.panels.isEmpty)
    }

    @Test("恢复备份收起旧收工草稿，旧保存回调不能覆盖导入的首件事项")
    func replacementInvalidatesOldFirstTaskDraft() throws {
        let rig = try CoordinatorRig(now: testDate("2026-11-02T23:00:00Z"), wrapUp: true)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 1)
        let prompt = try #require(rig.notifications.delivered.first?.prompt)
        rig.notifications.onAction?(prompt.id, .writeNextFirstTask)
        #expect(rig.presenter.writing.last?.id == prompt.id)
        var incoming = WorkspaceSnapshot.empty(now: rig.controller.now, timeZone: TimeZone(secondsFromGMT: 0)!)
        incoming.nextFirstTask = NextFirstTask(day: DayBoundary(incoming).day(containing: rig.controller.now).adding(days: 1),
                                              title: "从备份恢复的安排")
        try rig.controller.replace(with: incoming)
        // 旧浮窗的回调先于观察刷新到达，也不能写进新的工作区。
        rig.presenter.onReminderAction?(prompt.id, .saveNextFirstTask(title: "旧草稿"))
        #expect(rig.presenter.dismissed.contains(prompt.id))
        #expect(rig.controller.snapshot.nextFirstTask == incoming.nextFirstTask)
        #expect(rig.controller.snapshot.arrivals.isEmpty)
    }

    @Test("替换保存失败保留原提醒轮次和替换标识")
    func failedReplacementKeepsOriginalRound() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 6)
        let prompt = try #require(rig.notifications.delivered.first?.prompt)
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
        #expect(rig.notifications.delivered.count == 1)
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
        #expect(rig.notifications.delivered.first?.prompt.kind == .start)
    }

    @Test("升级已有今日工作仍登记首启到达，允许暂停和收工提醒", arguments: [false, true])
    func existingWorkAllowsInitialArrivalAndReminders(_ wrapUp: Bool) throws {
        let now = testDate(wrapUp ? "2026-11-02T23:00:00Z" : "2026-11-02T10:00:00Z")
        let rig = try CoordinatorRig(now: now, paused: true, arrived: false, wrapUp: wrapUp)
        defer { rig.coordinator.stop() }
        let sessions = rig.controller.snapshot.sessions
        rig.coordinator.start()
        #expect(rig.controller.snapshot.arrivals.first?.arrivedAt == now)
        #expect(rig.controller.snapshot.sessions == sessions)
        rig.advance(minutes: wrapUp ? 1 : 2)
        #expect(rig.notifications.delivered.first?.prompt.kind == (wrapUp ? .wrapUp : .pause))
    }

    @Test("通知送达失败沿用原 ID 重试，不重复扣减额度")
    func notificationDeliveryFailureRetriesOriginalID() throws {
        let rig = try CoordinatorRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        rig.advance(minutes: 6)
        let prompt = try #require(rig.notifications.delivered.first?.prompt)
        rig.coordinator.notificationDeliveryFailed(prompt.id)
        rig.coordinator.refresh()
        #expect(rig.notifications.delivered.count == 2)
        #expect(rig.notifications.delivered.last?.prompt.id == prompt.id)
        #expect(rig.controller.snapshot.reminderLedger.first?.notificationIDs == [prompt.id])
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
    let notifications: CoordinatorNotifications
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
            initial.reminderPreferences.escalationMinutes = 1
            initial.reminderPreferences.wrapUpEnabled = wrapUp
            initial.reminderPreferences.paceColorEnabled = false
            let day = DayBoundary(initial).day(containing: now)
            initial.nextFirstTask = NextFirstTask(day: day, title: "继续复习")
            if arrived { initial.arrivals = [ArrivalRecord(day: day, arrivedAt: now)] }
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
        notifications = CoordinatorNotifications(store: store)
        presenter = CoordinatorPresenter(store: store)
        coordinator = ReminderCoordinator(controller: controller, presence: presence,
            notifications: notifications, presenter: presenter, ticker: ticker, interactive: interactive)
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
private final class CoordinatorNotifications: ReminderNotifying {
    private let store: MemorySessionStore
    var availabilityReads = 0
    var isAvailable: Bool { availabilityReads += 1; return true }
    var onAction: ((UUID, ReminderAction) -> Void)?
    var delivered: [CoordinatorDelivery] = []
    var withdrawn: [UUID] = []
    init(store: MemorySessionStore) { self.store = store }
    func deliver(_ prompt: ReminderPrompt) { delivered.append(CoordinatorDelivery(prompt: prompt, snapshot: store.snapshot)) }
    func withdraw(_ id: UUID) { withdrawn.append(id) }
}

@MainActor
private final class CoordinatorPresenter: StatusPresenting {
    private let store: MemorySessionStore
    var onReminderAction: ((UUID, ReminderAction) -> Void)?
    var rendered: [MenuBarPresentation] = []
    var panels: [CoordinatorDelivery] = []
    var writing: [ReminderPrompt] = []
    var dismissed: [UUID] = []
    var opened = 0
    init(store: MemorySessionStore) { self.store = store }
    func render(_ presentation: MenuBarPresentation) { rendered.append(presentation) }
    func openPanel() { opened += 1 }
    func presentReminder(_ prompt: ReminderPrompt) { panels.append(CoordinatorDelivery(prompt: prompt, snapshot: store.snapshot)) }
    func dismissReminder(_ id: UUID) { dismissed.append(id) }
    func beginNextFirstTask(_ prompt: ReminderPrompt) { writing.append(prompt) }
}
