/**
 * [INPUT]: 依赖统一工作台导航、计划快照、固定时间与工作台离屏宿主。
 * [OUTPUT]: 验证工具栏分段跨页选择、计划页编辑、草稿保护及取消不写快照。
 * [POS]: 覆盖单窗口整合后的入口契约；不打开真实用户窗口或数据库。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import Testing
@testable import FocusDesk

@Suite("工作台导航")
@MainActor
struct WorkbenchNavigationTests {
    @Test("四页工具栏的分段脱离共享玻璃，页内选择和外部定位保持同步")
    func toolbarSelectionOnEntry() async throws {
        _ = NSApplication.shared
        let workspace = try PreviewWorkspace()
        let navigation = workspace.navigation
        navigation.page = .plan
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let view = WorkbenchView(controller: workspace.controller, plan: workspace.plan,
                                 backup: try BackupService(directory: directory), navigation: navigation)
        let host = WorkbenchRenderingTests()
        let (window, root) = host.host(view, size: NSSize(width: 780, height: 600), windowChrome: true)
        defer { window.contentViewController = nil; window.close() }
        try await host.settle(root)

        let pages: [(WorkbenchPage, String, [String])] = [
            (.categories, "category.section", CategorySection.allCases.map(\.title)),
            (.settings, "settings.section", SettingsSection.allCases.map(\.title)),
            (.preview, "preview.section", PreviewSection.allCases.map(\.title)),
            (.overview, "review.period", ReviewPeriod.allCases.map(\.title))
        ]
        for (page, id, labels) in pages + pages {
            navigation.page = page
            try await host.settle(root)
            let control = try host.narrowToolbarSegments(in: window, identifier: id)
            #expect(!sequence(first: control as NSView, next: \.superview).contains { $0 is NSGlassEffectView },
                    "工具栏分段使用静态背景，避免跨页时玻璃投影过渡")
            #expect((0..<control.segmentCount).map { control.label(forSegment: $0) } == labels)
            let index: Int? = switch page {
            case .overview: ReviewPeriod.allCases.firstIndex(of: navigation.period)
            case .categories: CategorySection.allCases.firstIndex(of: navigation.categorySection)
            default: 0
            }
            #expect(control.selectedSegment == index)
            guard page == .overview || page == .categories else { continue }
            control.selectedSegment = labels.count - 1
            control.sendAction(control.action, to: control.target)
            if page == .overview { #expect(navigation.period == .lastWeek) }
            else { #expect(navigation.categorySection == .recentItems) }
        }
        navigation.period = .thisWeek
        try await host.settle(root)
        let control = try host.narrowToolbarSegments(in: window, identifier: "review.period")
        #expect(control.selectedSegment == 1)
    }

    @Test("设置跳到计划页编辑目标；草稿存在时不能回到设置")
    func settingsGoalEditorOpensPlan() {
        let navigation = WorkbenchNavigation()
        navigation.showSettings()
        navigation.showGoalEditor()
        #expect(navigation.page == .plan)
        #expect(navigation.planEditor?.id == "daily-goal")
        navigation.showSettings()
        #expect(navigation.page == .plan)
        navigation.planEditor = nil
        navigation.showSettings()
        #expect(navigation.page == .settings)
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
