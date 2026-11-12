/**
 * [INPUT]: 依赖统一工作台导航、计划快照与固定时间。
 * [OUTPUT]: 验证浮窗直达编辑、设置原地编辑、跨页草稿保护及取消不写快照。
 * [POS]: 覆盖单窗口整合后的入口契约；不打开真实用户窗口或数据库。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("工作台导航")
@MainActor
struct WorkbenchNavigationTests {
    @Test("设置调整目标时保留当前页面，取消后继续调整提醒")
    func settingsGoalEditorKeepsContext() {
        let navigation = WorkbenchNavigation()
        navigation.showSettings()
        navigation.showGoalEditor(on: .settings)
        #expect(navigation.page == .settings)
        #expect(navigation.planEditor?.id == "daily-goal")
        navigation.showGoalEditor()
        #expect(navigation.page == .settings)
        navigation.planEditor = nil
        #expect(navigation.page == .settings)
        navigation.showGoalEditor()
        #expect(navigation.page == .plan)
    }

    @Test("记录或分类编辑期间，侧栏和外部入口不能切走草稿")
    func childEditorBlocksNavigation() {
        let navigation = WorkbenchNavigation()
        let now = testDate("2026-11-02T12:00:00Z")
        navigation.showDay(now)
        navigation.isPagePresenting = true
        navigation.showSettings()
        navigation.showGoalEditor()
        navigation.page = .plan
        navigation.showDay(now.addingTimeInterval(-86400))
        #expect(navigation.page == .records)
        #expect(navigation.selectedDate == now)
        #expect(navigation.planEditor == nil)
        navigation.isPagePresenting = false
        navigation.showSettings()
        #expect(navigation.page == .settings)
    }

    @Test("从记录直达计划编辑，已有草稿不被第二个入口替换")
    func editingTargetSurvivesAnotherEntry() throws {
        let now = testDate("2026-11-02T12:00:00Z")
        let record = CountdownRecord(title: "考试", startDay: CalendarDay(year: 2026, month: 11, day: 2),
                                     targetDay: CalendarDay(year: 2026, month: 12, day: 12))
        let navigation = WorkbenchNavigation()
        navigation.showDay(now)
        navigation.showCountdownEditor(record)
        #expect(navigation.page == .plan)
        let firstTarget = try #require(navigation.planEditor)
        navigation.showGoalEditor()
        #expect(navigation.planEditor?.id == firstTarget.id)
        navigation.planEditor = nil
        navigation.showGoalEditor()
        #expect(navigation.planEditor?.id != firstTarget.id)
    }

    @Test("新建与取消不写入快照，置顶已满时仍可添加普通日期")
    func cancelledDraftDoesNotMutateSnapshot() throws {
        let now = testDate("2026-11-02T12:00:00Z")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        snapshot.countdowns = (1...2).map {
            CountdownRecord(title: "日期 \($0)", startDay: CalendarDay(year: 2026, month: 11, day: 2),
                            targetDay: CalendarDay(year: 2026, month: 12, day: $0))
        }
        let original = snapshot
        let navigation = WorkbenchNavigation()
        navigation.addCountdown(in: snapshot, now: now)
        let target = try #require(navigation.planEditor)
        guard case .countdown(let draft) = target else { Issue.record("新增入口必须打开日期草稿"); return }
        #expect(navigation.page == .plan)
        #expect(!draft.isPinned)
        #expect(draft.title.isEmpty)
        #expect(draft.startDay.storageValue == "2026-11-02")
        navigation.planEditor = nil
        #expect(snapshot == original)
    }
}
