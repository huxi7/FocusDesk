/**
 * [INPUT]: 依赖真实 FeedbackCoordinator、可控时钟、内存存储，以及假的脉冲、小卡、仪式三个呈现方。
 * [OUTPUT]: 验证先登记后庆祝、启动时已达成只登记、保存失败重试、跨日再次具备资格；
 *           仪式到期、让位、补做、手动收束与完成回调；非交互装配静默；工作区替换回到首次求值；
 *           运行中的求值不派生全量历史；真实宿主试播不保存，不被求值收走，结束后恢复真实仪式；试播中真实达成照常登记与呈现，登记失败后可重试。
 * [POS]: App 与 Domain 的集成验收。脉冲和小卡记录落盘顺序；仪式试播使用屏幕外宿主，不装配 AppServices。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import AppKit
import Testing
@testable import FocusDesk

@Suite("反馈协调器", .serialized)
@MainActor
struct FeedbackCoordinatorTests {
    private func day(_ value: String) -> CalendarDay { try! CalendarDay(storageValue: value) }

    // MARK: - 达成庆祝

    @Test("跨过目标的那一刻先登记账本，再脉冲与小卡各一次；继续求值不重复")
    func crossingGoalPersistsBeforePresenting() throws {
        let rig = try FeedbackRig()
        defer { rig.coordinator.stop() }
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.coordinator.start()
        rig.advance(seconds: 3599)
        #expect(rig.log.events.isEmpty)
        #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == nil)

        rig.advance(seconds: 1)
        #expect(rig.log.events == [.pulse(savedDay: day("2026-11-05")), .card(savedDay: day("2026-11-05"))])
        let celebration = try #require(rig.card.presented.first)
        #expect(celebration.day == day("2026-11-05") && celebration.isFirstAchievement && celebration.detail == "第一次达成每日目标")
        #expect(rig.store.snapshot == rig.controller.snapshot)

        for _ in 0..<5 { rig.advance(seconds: 1) }
        try rig.controller.end()
        rig.coordinator.refresh()
        #expect(rig.pulse.count == 1 && rig.card.presented.count == 1)
    }

    @Test("启动时已经达成：只登记账本，不呈现；次日跨过目标照常庆祝")
    func achievedBeforeStartIsRegisteredSilently() throws {
        let rig = try FeedbackRig()
        defer { rig.coordinator.stop() }
        try rig.work(hours: 2)
        rig.coordinator.start()
        #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == day("2026-11-05"))
        #expect(rig.store.snapshot == rig.controller.snapshot)
        rig.advance(seconds: 60)
        #expect(rig.log.events.isEmpty)

        // 跨日后重新具备资格。前一天已达成，所以只有日常文案。
        rig.clock.advance(24 * 3600)
        rig.coordinator.refresh()
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.advance(seconds: 3600)
        let celebration = try #require(rig.card.presented.first)
        #expect(rig.pulse.count == 1 && rig.card.presented.count == 1)
        #expect(celebration.day == day("2026-11-06") && celebration.detail == nil && celebration.streakDays == 2)
        #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == day("2026-11-06"))
    }

    @Test("登记失败不呈现；存储恢复后的下一次求值呈现")
    func failedSaveDefersCelebration() throws {
        let rig = try FeedbackRig()
        defer { rig.coordinator.stop() }
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.coordinator.start()
        rig.advance(seconds: 3599)
        rig.store.failSaves = true
        rig.advance(seconds: 1)
        rig.advance(seconds: 1)
        #expect(rig.log.events.isEmpty)
        #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == nil)
        #expect(rig.controller.errorMessage != nil)

        rig.store.failSaves = false
        rig.advance(seconds: 1)
        #expect(rig.log.events == [.pulse(savedDay: day("2026-11-05")), .card(savedDay: day("2026-11-05"))])
        #expect(rig.controller.errorMessage == nil)
    }

    @Test("启动时已达成而登记失败：恢复后仍然只登记，不补发小卡")
    func failedSilentRegistrationStaysSilent() throws {
        let rig = try FeedbackRig()
        defer { rig.coordinator.stop() }
        try rig.work(hours: 2)
        rig.store.failSaves = true
        rig.coordinator.start()
        #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == nil)
        rig.store.failSaves = false
        rig.advance(seconds: 60)
        #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == day("2026-11-05"))
        #expect(rig.log.events.isEmpty)
    }

    @Test("目标未设置或停用时不庆祝，账本不变", arguments: [false, true])
    func inactiveGoalNeverCelebrates(_ disabled: Bool) throws {
        let rig = try FeedbackRig(goal: disabled ? DailyGoal(targetSeconds: 3600, isEnabled: false, floorSeconds: 1800) : nil)
        defer { rig.coordinator.stop() }
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.coordinator.start()
        rig.advance(seconds: 3600)
        rig.advance(seconds: 3600)
        #expect(rig.log.events.isEmpty)
        #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == nil)
    }

    @Test("改目标后直接达成：只登记账本，不呈现；专注跨过新目标时照常庆祝", arguments: [false, true])
    func goalEditIsNotACrossing(_ lowersBelowProgress: Bool) throws {
        let rig = try FeedbackRig(goal: DailyGoal(targetSeconds: 4 * 3600, floorSeconds: 1800))
        defer { rig.coordinator.stop() }
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.coordinator.start()
        rig.advance(seconds: 2 * 3600)
        #expect(rig.log.events.isEmpty)

        try plan.saveGoal(DailyGoal(targetSeconds: (lowersBelowProgress ? 1 : 3) * 3600, floorSeconds: 1800))
        rig.coordinator.refresh()
        #expect(rig.log.events.isEmpty)
        if lowersBelowProgress {
            #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == day("2026-11-05"))
            rig.advance(seconds: 3600)
            #expect(rig.log.events.isEmpty, "已登记的日子不再庆祝")
        } else {
            #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == nil)
            rig.advance(seconds: 3599)
            #expect(rig.log.events.isEmpty)
            rig.advance(seconds: 1)
            #expect(rig.pulse.count == 1 && rig.card.presented.count == 1)
        }
    }

    @Test("同一统计日至多一次；跨日后再次庆祝")
    func nextDayCelebratesAgain() throws {
        let rig = try FeedbackRig()
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        for expected in 1...2 {
            try rig.controller.start(title: "导数", categoryID: nil)
            rig.advance(seconds: 3600)
            rig.advance(seconds: 1800)
            try rig.controller.end()
            rig.coordinator.refresh()
            #expect(rig.pulse.count == expected && rig.card.presented.count == expected)
            rig.clock.advance(22.5 * 3600)
            rig.coordinator.refresh()
        }
        #expect(rig.card.presented.map(\.day) == [day("2026-11-05"), day("2026-11-06")])
        #expect(rig.card.presented.map(\.detail) == ["第一次达成每日目标", nil])
    }

    @Test("运行中的逐秒求值不派生全量历史；只在跨过目标的那一刻派生一次")
    func runningEvaluationSkipsFullHistory() throws {
        let rig = try FeedbackRig()
        defer { rig.coordinator.stop() }
        try rig.work(hours: 0.25)
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.coordinator.start()
        for _ in 0..<120 { rig.advance(seconds: 1) }
        try rig.controller.pause()
        for _ in 0..<60 { rig.advance(seconds: 1) }
        try rig.controller.resume()
        #expect(rig.derivations == 0)

        rig.advance(seconds: 2700)
        #expect(rig.card.presented.count == 1 && rig.derivations == 1)
        for _ in 0..<60 { rig.advance(seconds: 1) }
        #expect(rig.derivations == 1)
    }

    @Test("空闲时事实不变就复用历史；记录变化或跨日后重新派生")
    func idleEvaluationReusesHistory() throws {
        let rig = try FeedbackRig(goal: nil)
        defer { rig.coordinator.stop() }
        try rig.work(hours: 1)
        rig.coordinator.start()
        #expect(rig.derivations == 1)
        for _ in 0..<10 { rig.advance(seconds: 60) }
        #expect(rig.derivations == 1)

        try rig.work(hours: 0.5)
        rig.coordinator.refresh()
        #expect(rig.derivations == 2)
        rig.clock.advance(24 * 3600)
        rig.coordinator.refresh()
        rig.coordinator.refresh()
        #expect(rig.derivations == 3)
    }

    // MARK: - 日结束仪式

    @Test("收工钟点前不呈现；到点且空闲时呈现当天；计时进行中收起，结束后再次呈现")
    func ritualFollowsCutoffAndYieldsToTiming() throws {
        let rig = try FeedbackRig(goal: nil)
        defer { rig.coordinator.stop() }
        try rig.work(hours: 2)
        rig.coordinator.start()
        #expect(rig.ritual.visible == nil && rig.ritual.presentCount == 0)
        rig.advance(seconds: 12.5 * 3600 - 1)
        #expect(rig.ritual.visible == nil && rig.ritual.presentCount == 0)

        rig.advance(seconds: 1)
        #expect(rig.controller.now == testDate("2026-11-05T23:30:00Z"))
        let summary = try #require(rig.ritual.visible)
        #expect(summary.day == day("2026-11-05") && !summary.isMakeup)
        #expect(summary.total == TimeInterval(2 * 3600))

        try rig.controller.start(title: "夜读", categoryID: nil)
        rig.coordinator.refresh()
        #expect(rig.ritual.visible == nil, "收工后继续专注时不打断")
        rig.advance(seconds: 600)
        try rig.controller.pause()
        rig.coordinator.refresh()
        #expect(rig.ritual.visible == nil, "暂停中的记录仍未结束")
        try rig.controller.end()
        rig.coordinator.refresh()
        #expect(rig.ritual.visible?.day == day("2026-11-05"))
        #expect(rig.ritual.visible?.total == TimeInterval(2 * 3600 + 600))
    }

    @Test("完成回调保存账本并收起；保存失败时保留面板")
    func completingRitualSavesLedger() throws {
        let rig = try FeedbackRig(goal: nil, now: testDate("2026-11-05T20:00:00Z"))
        defer { rig.coordinator.stop() }
        try rig.work(hours: 2)
        rig.coordinator.start()
        rig.advance(seconds: 1.5 * 3600)
        let summary = try #require(rig.ritual.visible)
        let complete = try #require(rig.ritual.onCompleteRitual)

        rig.store.failSaves = true
        #expect(!complete(summary.day))
        #expect(rig.ritual.visible != nil && rig.controller.snapshot.ritualState.lastRitualDay == nil)
        #expect(rig.controller.errorMessage != nil)

        rig.store.failSaves = false
        #expect(complete(summary.day))
        #expect(rig.controller.snapshot.ritualState.lastRitualDay == day("2026-11-05"))
        #expect(rig.store.snapshot == rig.controller.snapshot)
        #expect(rig.ritual.visible == nil)
        rig.advance(seconds: 60)
        #expect(rig.ritual.visible == nil, "已收束的日子不再呈现")
    }

    @Test("昨天未收束时次日呈现昨天；过了日界不再呈现")
    func makeupRitualExpiresAtBoundary() throws {
        let rig = try FeedbackRig(goal: nil, now: testDate("2026-11-05T20:00:00Z"))
        defer { rig.coordinator.stop() }
        try rig.work(hours: 2)
        rig.coordinator.start()
        #expect(rig.ritual.visible == nil)
        // 22:00 结束后电脑关闭，次日 09:00 回来。
        rig.advance(seconds: 11 * 3600)
        let summary = try #require(rig.ritual.visible)
        #expect(summary.day == day("2026-11-05") && summary.isMakeup)

        rig.advance(seconds: 19 * 3600 - 1)
        #expect(rig.ritual.visible?.day == day("2026-11-05"))
        rig.advance(seconds: 1)
        #expect(rig.controller.now == testDate("2026-11-07T04:00:00Z"))
        #expect(rig.ritual.visible == nil, "补做过期即丢弃，不堆积")
        #expect(rig.controller.snapshot.ritualState.lastRitualDay == nil)
    }

    // MARK: - 手动收束

    @Test("收工前手动收束：呈现今天，后续求值不收起；完成后清除标记")
    func manualWrapUpHoldsUntilCompleted() throws {
        let rig = try FeedbackRig(goal: nil)
        defer { rig.coordinator.stop() }
        rig.coordinator.start()
        #expect(!rig.coordinator.presentManualRitual(), "没有专注的日子不提供收束")
        #expect(rig.ritual.presentCount == 0)

        try rig.work(hours: 1)
        rig.coordinator.refresh()
        #expect(rig.ritual.visible == nil)
        #expect(rig.coordinator.presentManualRitual())
        #expect(rig.ritual.visible?.day == day("2026-11-05"))
        // 面板被日常浮窗挡住时，后续求值再次呈现；呈现方幂等。
        let presented = rig.ritual.presentCount
        rig.advance(seconds: 60)
        rig.advance(seconds: 60)
        #expect(rig.ritual.visible?.day == day("2026-11-05"))
        #expect(rig.ritual.presentCount == presented + 2)

        #expect(rig.ritual.onCompleteRitual?(day("2026-11-05")) == true)
        #expect(rig.ritual.visible == nil)
        #expect(rig.controller.snapshot.ritualState.lastRitualDay == day("2026-11-05"))
        rig.advance(seconds: 60)
        #expect(rig.ritual.visible == nil)
        #expect(!rig.coordinator.presentManualRitual(), "已收束的日子不再提供收束")
    }

    @Test("手动收束期间开始计时：收起面板并清除标记，结束后不自动恢复")
    func manualWrapUpYieldsToNewSession() throws {
        let rig = try FeedbackRig(goal: nil)
        defer { rig.coordinator.stop() }
        try rig.work(hours: 1)
        rig.coordinator.start()
        #expect(rig.coordinator.presentManualRitual())
        try rig.controller.start(title: "再做一组", categoryID: nil)
        rig.coordinator.refresh()
        #expect(rig.ritual.visible == nil)
        #expect(!rig.coordinator.presentManualRitual(), "计时进行中不提供收束")
        rig.advance(seconds: 600)
        try rig.controller.end()
        rig.coordinator.refresh()
        #expect(rig.ritual.visible == nil, "标记已清除，收工钟点前不再呈现")
    }

    @Test("手动收束今天优先于昨天的补做；跨日后标记失效")
    func manualWrapUpOutranksMakeup() throws {
        let rig = try FeedbackRig(goal: nil, now: testDate("2026-11-05T20:00:00Z"))
        defer { rig.coordinator.stop() }
        try rig.work(hours: 2)
        rig.coordinator.start()
        rig.clock.advance(11 * 3600)
        try rig.work(hours: 1)
        rig.coordinator.refresh()
        #expect(rig.ritual.visible?.day == day("2026-11-05"))
        #expect(rig.coordinator.presentManualRitual())
        #expect(rig.ritual.visible?.day == day("2026-11-06"))
        rig.advance(seconds: 60)
        #expect(rig.ritual.visible?.day == day("2026-11-06"))

        // 次日 04:00 之后：6 日成为昨天，由补做规则接手；7 日没有手动标记。
        rig.advance(seconds: 18 * 3600)
        #expect(rig.controller.now > testDate("2026-11-07T04:00:00Z"))
        #expect(rig.ritual.visible?.day == day("2026-11-06") && rig.ritual.visible?.isMakeup == true)
        #expect(!rig.coordinator.presentManualRitual(), "7 日没有专注")
    }

    // MARK: - 开发试播

    @Test("三种庆祝试播同时调用脉冲与小卡，不登记也不消耗真实庆祝资格")
    func celebrationPreviewDoesNotWrite() throws {
        let rig = try FeedbackRig()
        defer { rig.coordinator.stop() }
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.coordinator.start()
        let snapshot = rig.store.snapshot
        let saves = rig.store.saveAttempts
        for sample in CelebrationSample.allCases {
            rig.coordinator.presentCelebration(sample.celebration(on: day("2026-11-05")))
        }
        #expect(rig.card.presented.count == 3 && rig.pulse.count == 3)
        #expect(rig.log.events == Array(repeating: [.pulse(savedDay: nil), .card(savedDay: nil)], count: 3).flatMap { $0 })
        #expect(rig.store.snapshot == snapshot && rig.store.saveAttempts == saves)
        rig.advance(seconds: 3600)
        #expect(rig.pulse.count == 4 && rig.card.presented.count == 4)
        #expect(rig.store.snapshot.ritualState.lastCelebratedDay == day("2026-11-05"))
    }

    @Test("仪式试播中跨过真实目标仍先登记再呈现；失败可重试，结束试播不重复", arguments: [false, true])
    func crossingGoalDuringRitualPreview(retrySave: Bool) throws {
        _ = NSApplication.shared
        let rig = try FeedbackRig()
        let host = RitualPanelHost(anchor: { nil }, isBlocked: { false },
                                   visibleFrame: { _ in NSRect(x: -50_000, y: -50_000, width: 1440, height: 900) })
        let coordinator = FeedbackCoordinator(controller: rig.controller, ticker: rig.ticker,
                                               pulse: rig.pulse, celebration: rig.card, ritual: host)
        host.onPreviewEnd = { coordinator.refresh() }
        defer { host.onPreviewEnd = nil; coordinator.stop(); host.stop() }
        try rig.controller.start(title: "导数", categoryID: nil)
        coordinator.start()
        let summary = RitualSample.floor.summary(on: day("2026-11-05"))
        let savesBeforePreview = rig.store.saveAttempts
        host.presentPreview(summary)
        #expect(rig.store.saveAttempts == savesBeforePreview)
        rig.clock.advance(3599)
        coordinator.refresh()
        #expect(rig.log.events.isEmpty)
        rig.clock.advance(1)
        rig.store.failSaves = retrySave
        coordinator.refresh()
        if retrySave {
            #expect(rig.log.events.isEmpty)
            #expect(rig.store.snapshot.ritualState.lastCelebratedDay == nil)
            #expect(host.isPreviewing && host.state.summary == summary)
            rig.store.failSaves = false
            coordinator.refresh()
        }
        let today = day("2026-11-05")
        #expect(rig.log.events == [.pulse(savedDay: today), .card(savedDay: today)])
        #expect(rig.card.presented.first?.day == today)
        #expect(rig.store.snapshot.ritualState.lastCelebratedDay == today)
        #expect(host.isPreviewing && host.isVisible && host.state.summary == summary)
        let saved = rig.store.snapshot
        let savesAfterCelebration = rig.store.saveAttempts
        host.completeRitual()
        for _ in 0..<3 { coordinator.refresh() }
        #expect(!host.isPreviewing && !host.isVisible)
        #expect(rig.pulse.count == 1 && rig.card.presented.count == 1)
        #expect(rig.store.snapshot == saved && rig.store.saveAttempts == savesAfterCelebration)
        #expect(saved.ritualState.lastRitualDay == nil)
    }

    @Test("真实仪式求值不收走或覆盖试播，关闭不保存，结束后恢复真实求值", arguments: [false, true])
    func ritualPreviewProtectsAndResumes(hasDueRitual: Bool) throws {
        _ = NSApplication.shared
        let rig = try FeedbackRig(goal: nil, now: testDate("2026-11-05T23:40:00Z"))
        if hasDueRitual { try rig.work(hours: 0.1) }
        let host = RitualPanelHost(anchor: { nil }, isBlocked: { false },
                                   visibleFrame: { _ in NSRect(x: -50_000, y: -50_000, width: 1440, height: 900) })
        let coordinator = FeedbackCoordinator(controller: rig.controller, ticker: rig.ticker,
                                               pulse: rig.pulse, celebration: rig.card, ritual: host)
        host.onPreviewEnd = { coordinator.refresh() }
        defer { host.onPreviewEnd = nil; coordinator.stop(); host.stop() }
        coordinator.start()
        #expect(host.isVisible == hasDueRitual)
        let before = rig.store.snapshot
        let saves = rig.store.saveAttempts
        for sample in RitualSample.allCases {
            let summary = sample.summary(on: day("2026-11-05"))
            host.presentPreview(summary)
            for _ in 0..<3 { coordinator.refresh() }
            #expect(!coordinator.presentManualRitual())
            #expect(host.isPreviewing && host.isVisible && host.state.summary == summary)
            #expect(host.onCompleteRitual?(summary.day) == false, "真实回调不能收束试播")
            host.dismissRitual()
            #expect(host.isVisible && host.state.summary == summary)

            if sample == .makeup { host.panel.onEscape?() }
            else { host.completeRitual() }
            #expect(!host.isPreviewing && host.isVisible == hasDueRitual)
            #expect(host.day == (hasDueRitual ? day("2026-11-05") : nil))
            #expect(rig.store.snapshot == before && rig.store.saveAttempts == saves)
        }
        if hasDueRitual {
            host.completeRitual()
            #expect(rig.store.snapshot.ritualState.lastRitualDay == day("2026-11-05"))
            #expect(!host.isVisible && host.day == nil)
        }
    }

    // MARK: - 装配边界

    @Test("试播期间替换工作区：示例继续显示，旧真实仪式不恢复，不写入新工作区")
    func replacingWorkspaceDuringPreviewDropsSuspendedRitual() throws {
        _ = NSApplication.shared
        let rig = try FeedbackRig(goal: nil, now: testDate("2026-11-05T23:40:00Z"))
        try rig.work(hours: 0.1)
        let host = RitualPanelHost(anchor: { nil }, isBlocked: { false },
                                   visibleFrame: { _ in NSRect(x: -50_000, y: -50_000, width: 1440, height: 900) })
        let coordinator = FeedbackCoordinator(controller: rig.controller, ticker: rig.ticker,
                                               pulse: rig.pulse, celebration: rig.card, ritual: host)
        host.onPreviewEnd = { coordinator.refresh() }
        defer { host.onPreviewEnd = nil; coordinator.stop(); host.stop() }
        coordinator.start()
        #expect(host.isVisible && host.day == day("2026-11-05"), "旧工作区的真实仪式已经在屏")
        let sample = RitualSample.floor.summary(on: day("2026-11-05"))
        host.presentPreview(sample)
        try rig.controller.replace(with: .empty(now: rig.controller.now, timeZone: TimeZone(secondsFromGMT: 0)!))
        coordinator.refresh()
        let replaced = rig.store.snapshot
        let saves = rig.store.saveAttempts
        #expect(host.isPreviewing && host.state.summary == sample)
        host.completeRitual()
        #expect(!host.isVisible && host.day == nil)
        #expect(rig.store.snapshot == replaced && rig.store.saveAttempts == saves)
    }

    @Test("非交互装配：三个呈现方都不被调用，账本不变，不接回调")
    func nonInteractiveStaysSilent() throws {
        let rig = try FeedbackRig(now: testDate("2026-11-05T20:00:00Z"), interactive: false)
        try rig.work(hours: 2)
        rig.coordinator.start()
        let before = rig.controller.snapshot
        rig.advance(seconds: 1.5 * 3600)
        #expect(!rig.coordinator.presentManualRitual())
        rig.coordinator.stop()
        #expect(rig.log.events.isEmpty)
        #expect(rig.ritual.presentCount == 0 && rig.ritual.dismissCount == 0)
        #expect(rig.ritual.onCompleteRitual == nil)
        #expect(rig.controller.snapshot == before && rig.derivations == 0)
    }

    @Test("停止后撤下回调并收起仪式；不再求值")
    func stopReleasesRitual() throws {
        let rig = try FeedbackRig(goal: nil, now: testDate("2026-11-05T20:00:00Z"))
        try rig.work(hours: 2)
        rig.coordinator.start()
        rig.advance(seconds: 1.5 * 3600)
        #expect(rig.ritual.visible != nil && rig.ritual.onCompleteRitual != nil)
        rig.coordinator.stop()
        #expect(rig.ritual.visible == nil && rig.ritual.onCompleteRitual == nil)
        let presented = rig.ritual.presentCount
        rig.advance(seconds: 60)
        #expect(rig.ritual.presentCount == presented)
    }

    @Test("工作区替换后回到首次求值：已达成的只登记，手动标记清除，旧回调不写入新工作区")
    func replacementResetsToFirstEvaluation() throws {
        let rig = try FeedbackRig()
        defer { rig.coordinator.stop() }
        try rig.work(hours: 0.5)
        rig.coordinator.start()
        #expect(rig.coordinator.presentManualRitual())
        #expect(rig.ritual.visible?.day == day("2026-11-05"))

        // 导入的工作区今天已经达成，账本没有登记。
        var incoming = rig.controller.snapshot
        let now = rig.controller.now
        incoming.sessions.append(endedSession(start: now.addingTimeInterval(-7200), end: now.addingTimeInterval(-1800)))
        try rig.controller.replace(with: incoming)
        // 旧面板的回调先于观察刷新到达，也不能把旧的收束写进新的工作区。
        #expect(rig.ritual.onCompleteRitual?(day("2026-11-05")) == false)
        #expect(rig.controller.snapshot.ritualState.lastRitualDay == nil)
        #expect(rig.ritual.visible == nil, "手动标记不带进新的工作区")
        #expect(rig.controller.snapshot.ritualState.lastCelebratedDay == day("2026-11-05"))
        #expect(rig.log.events.isEmpty, "导入时已经达成的不补发小卡")
        rig.advance(seconds: 60)
        #expect(rig.log.events.isEmpty && rig.ritual.visible == nil)
    }

    @Test("快照与标签时钟变化无需手动刷新即可驱动求值")
    func observationDrivesEvaluation() async throws {
        let rig = try FeedbackRig(goal: nil, now: testDate("2026-11-05T23:40:00Z"))
        defer { rig.ticker.stop(); rig.coordinator.stop() }
        rig.coordinator.start()
        rig.ticker.start(controller: rig.controller)
        try rig.controller.start(title: "夜读", categoryID: nil)
        rig.clock.advance(600)
        try rig.controller.end()
        for _ in 0..<50 where rig.ritual.visible == nil { try await Task.sleep(for: .milliseconds(40)) }
        #expect(rig.ritual.visible?.day == day("2026-11-05"))

        // 标签时钟逐秒跳动时，运行中的记录跨过目标。
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        try plan.saveGoal(DailyGoal(targetSeconds: 900, floorSeconds: 900))
        try rig.controller.start(title: "再做一组", categoryID: nil)
        // 先让观察到的求值见证“尚未达成”，再推进时间跨过目标。
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.card.presented.isEmpty)
        rig.clock.advance(300)
        for _ in 0..<50 where rig.card.presented.isEmpty { try await Task.sleep(for: .milliseconds(40)) }
        #expect(rig.card.presented.count == 1 && rig.pulse.count == 1)
        #expect(rig.ritual.visible == nil)
    }
}

// MARK: - 测试装配

/// 目标 1 小时、保底 30 分钟；UTC，日界 04:00，收工钟点 23:30。
@MainActor
private final class FeedbackRig {
    let clock: TestClock
    let store: MemorySessionStore
    let controller: SessionController
    let ticker = MenuBarTicker()
    let log: FeedbackLog
    let pulse: FakePulse
    let card: FakeCelebrationCard
    let ritual = FakeRitual()
    private(set) var derivations = 0
    private(set) var coordinator: FeedbackCoordinator!

    init(goal: DailyGoal? = DailyGoal(targetSeconds: 3600, floorSeconds: 1800),
         now: Date = testDate("2026-11-05T09:00:00Z"), interactive: Bool = true) throws {
        clock = TestClock(now: now)
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.dailyGoal = goal
        store = MemorySessionStore(snapshot: snapshot)
        controller = try SessionController(store: store, clock: clock)
        log = FeedbackLog(store: store)
        pulse = FakePulse(log: log)
        card = FakeCelebrationCard(log: log)
        coordinator = FeedbackCoordinator(controller: controller, ticker: ticker, pulse: pulse,
                                          celebration: card, ritual: ritual, interactive: interactive) { [unowned self] in
            self.derivations += 1
            return FocusHistory(snapshot: $0, now: $1)
        }
    }

    func advance(seconds: TimeInterval) {
        clock.advance(seconds)
        coordinator.refresh()
    }

    /// 从当前时刻起完成一段已结束的专注。
    func work(hours: Double) throws {
        try controller.start(title: "导数", categoryID: nil)
        clock.advance(hours * 3600)
        try controller.end()
    }
}

/// 记录呈现发生时已经落盘的庆祝账本，用来证明“先保存，再呈现”。
@MainActor
private final class FeedbackLog {
    enum Event: Equatable {
        case pulse(savedDay: CalendarDay?)
        case card(savedDay: CalendarDay?)
    }

    private let store: MemorySessionStore
    private(set) var events: [Event] = []
    var savedDay: CalendarDay? { store.snapshot.ritualState.lastCelebratedDay }
    init(store: MemorySessionStore) { self.store = store }
    func record(_ event: Event) { events.append(event) }
}

@MainActor
private final class FakePulse: GoalPulsePresenting {
    private let log: FeedbackLog
    private(set) var count = 0
    init(log: FeedbackLog) { self.log = log }
    func pulseGoalAchieved() {
        count += 1
        log.record(.pulse(savedDay: log.savedDay))
    }
}

@MainActor
private final class FakeCelebrationCard: CelebrationPresenting {
    private let log: FeedbackLog
    private(set) var presented: [Celebration] = []
    init(log: FeedbackLog) { self.log = log }
    func presentCelebration(_ celebration: Celebration) {
        presented.append(celebration)
        log.record(.card(savedDay: log.savedDay))
    }
}

/// 与真实宿主一致：成功完成后自行收起；呈现与收起都幂等。
@MainActor
private final class FakeRitual: RitualPresenting {
    var onCompleteRitual: ((CalendarDay) -> Bool)?
    private(set) var visible: RitualSummary?
    private(set) var presentCount = 0
    private(set) var dismissCount = 0
    func presentRitual(_ summary: RitualSummary) {
        presentCount += 1
        visible = summary
    }
    func dismissRitual() {
        dismissCount += 1
        visible = nil
    }
}
