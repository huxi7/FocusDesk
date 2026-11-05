/**
 * [INPUT]: 依赖真实工作台、AppKit 布局与隔离的长期记录。
 * [OUTPUT]: 验证格式器复用、原生侧栏按钮位置与动画连续可见；显式测量交互耗时。
 * [POS]: 性能回归入口；同机同配置比较主线程耗时。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("回顾交互性能", .serialized)
@MainActor
struct ReviewPerformanceTests {
    @Test("复用格式器保留日期格式与时区隔离")
    func dateFormatsRemainIndependent() throws {
        let date = testDate("2026-11-01T07:30:00Z")
        for zoneName in ["Asia/Shanghai", "America/Los_Angeles", "UTC", "Asia/Shanghai"] {
            let zone = try #require(TimeZone(identifier: zoneName))
            for pattern in ["M月d日 EEEE", "M/d HH:mm", "yyyy年M月d日", "M/d HH:mm"] {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "zh_CN")
                formatter.timeZone = zone
                formatter.dateFormat = pattern
                for offset in [0.0, 3_600.0, 86_400.0] {
                    let value = date.addingTimeInterval(offset)
                    #expect(FocusPresentation.dayLabel(value, timeZone: zone, format: pattern) == formatter.string(from: value))
                }
            }
        }
    }

    @Test("原生侧栏按钮位于侧栏内部且收放期间不消失", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_PERFORMANCE"] != nil))
    func sidebarKeepsToolbarIdentity() async throws {
        _ = NSApplication.shared
        let rig = try TestRig()
        let navigation = WorkbenchNavigation()
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let content = WorkbenchView(controller: rig.controller,
                                    plan: FocusPlanController(workspace: rig.controller.workspace, now: { rig.clock.read().wall }),
                                    backup: try BackupService(directory: directory), navigation: navigation)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 650),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        let hosting = NSHostingController(rootView: content)
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 900, height: 650))
        defer { window.contentViewController = nil; window.close() }
        hosting.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let split = try #require(splitView(in: hosting.view))
        let splitController = try #require(split.delegate as? NSSplitViewController)
        let pane = try #require(splitController.splitViewItems.first { $0.behavior == .sidebar })
        #expect(pane.collapseBehavior == .useConstraints, "应用自身配置约束动画，测试不修改分栏行为")
        let toolbar = try #require(window.toolbar)
        let sidebarItems = toolbar.items.filter { $0.itemIdentifier.rawValue.contains("toggleSidebar") }
        try #require(sidebarItems.count == 1, "只保留一个侧栏按钮，实际为 \(sidebarItems.map { $0.itemIdentifier.rawValue })")
        for page in [WorkbenchPage.overview, .records] {
            navigation.page = page
            for width in [900.0, 780.0, 980.0, 840.0] {
                window.setContentSize(NSSize(width: width, height: 650))
                hosting.view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(150))
                let category = try #require(toolbar.items.first { $0.itemIdentifier.rawValue.hasPrefix("review.category") })
                let sidebar = try #require(toolbar.items.first { $0.itemIdentifier.rawValue.contains("toggleSidebar") })
                #expect(sidebar.itemIdentifier.rawValue == "com.apple.SwiftUI.navigationSplitView.toggleSidebar", "保留系统侧栏入口")
                let categoryWidth = try #require(category.view?.frame.width)
                #expect(category.itemIdentifier.rawValue == (width < 920 ? "review.category.compact" : "review.category.full"))
                #expect(abs(categoryWidth - (category.view?.intrinsicContentSize.width ?? 0)) < 0.5)
                for _ in 0..<2 {
                    let wasCollapsed = pane.isCollapsed
                    splitController.toggleSidebar(nil)
                    var animationWidths: [CGFloat] = []
                    for _ in 0..<20 {
                        try await Task.sleep(for: .milliseconds(20))
                        hosting.view.layoutSubtreeIfNeeded()
                        #expect(abs(window.frame.width - width) < 0.5, "侧栏收放在当前窗口内完成")
                        #expect(toolbar.items.contains { $0 === category }, "分类按钮应保持同一原生实例")
                        #expect(toolbar.items.contains { $0 === sidebar }, "侧栏按钮应保持同一原生实例")
                        #expect(toolbar.items.filter { $0.itemIdentifier.rawValue.contains("toggleSidebar") }.count == 1)
                        let visible = sidebar.isVisible
                        #expect(visible, "侧栏按钮在动画期间持续可见")
                        #expect(sidebar.view?.isHiddenOrHasHiddenAncestor == false)
                        #expect(sidebar.view?.window === window, "按钮持续附着在当前窗口")
                        animationWidths.append(split.arrangedSubviews[0].frame.width)
                        #expect(abs((category.view?.frame.width ?? 0) - categoryWidth) < 0.5,
                                "侧栏动画不能触发分类文字与图标互换")
                    }
                    #expect(pane.isCollapsed != wasCollapsed, "原生切换动作改变侧栏状态")
                    if !pane.isCollapsed {
                        let view = try #require(sidebar.view)
                        let frame = view.convert(view.bounds, to: nil)
                        let sidebarFrame = pane.viewController.view.convert(pane.viewController.view.bounds, to: nil)
                        #expect(frame.minX >= sidebarFrame.minX)
                        #expect(frame.maxX <= sidebarFrame.maxX, "展开后按钮必须位于侧栏内部")
                    }
                    #expect(Set(animationWidths.map { Int($0.rounded()) }).count > 2, "过渡期间保留侧栏宽度动画")
                }
                print("Toolbar identity verified page=\(page) width=\(width) category=\(categoryWidth)")
            }
        }
        for page in [WorkbenchPage.plan, .settings, .preview, .overview] {
            navigation.page = page
            hosting.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            #expect(pane.collapseBehavior == .useConstraints, "页面切换保留侧栏动画配置")
            let buttons = toolbar.items.filter { $0.itemIdentifier.rawValue.contains("toggleSidebar") }
            #expect(buttons.map { $0.itemIdentifier.rawValue } == ["com.apple.SwiftUI.navigationSplitView.toggleSidebar"],
                    "切换页面后只保留系统侧栏按钮")
        }
    }

    @Test("周期切换与侧栏调宽基准", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_PERFORMANCE"] != nil))
    func reviewInteractions() async throws {
        _ = NSApplication.shared
        let now = testDate("2026-11-05T10:00:00Z")
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        let calendar = TimeMath.calendar(timeZone: zone)
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: zone)
        for index in 0..<2_000 {
            let day = calendar.date(byAdding: .day, value: -(index / 4), to: calendar.startOfDay(for: now))!
            let start = day.addingTimeInterval(Double(8 + index % 4 * 2) * 3600)
            snapshot.sessions.append(endedSession(title: "事项 \(index % 12)", start: start, end: start.addingTimeInterval(3_600)))
        }
        let clock = TestClock(now: now)
        let controller = try SessionController(store: MemorySessionStore(snapshot: snapshot), clock: clock)
        let navigation = WorkbenchNavigation()
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let backup = try BackupService(directory: directory)
        let content = WorkbenchView(controller: controller,
                                    plan: FocusPlanController(workspace: controller.workspace, now: { now }),
                                    backup: backup, navigation: navigation)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        let hosting = NSHostingController(rootView: content)
        window.contentViewController = hosting
        defer { window.contentViewController = nil; window.close() }
        hosting.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

        var formatting: [Double] = []
        var statistics: [Double] = []
        var periods: [Double] = []
        var resizing: [Double] = []
        for index in 0..<24 {
            formatting.append(measure {
                for offset in 0..<100 {
                    _ = FocusPresentation.dayLabel(now.addingTimeInterval(Double(offset) * 60), timeZone: zone, format: "M/d HH:mm")
                }
            })
            statistics.append(measure {
                let summary = ReviewSummary(snapshot: snapshot, period: .recent, filter: .all, now: now)
                let insights = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
                #expect(insights.segmentCount > 0)
            })
            periods.append(measure {
                navigation.period = ReviewPeriod.allCases[index % ReviewPeriod.allCases.count]
                hosting.view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            })
            try await Task.sleep(for: .milliseconds(20))
        }
        let split = try #require(splitView(in: hosting.view))
        for index in 0..<48 {
            resizing.append(measure {
                split.setPosition(CGFloat(140 + index % 24 * 3), ofDividerAt: 0)
                hosting.view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            })
            try await Task.sleep(for: .milliseconds(20))
        }
        report("format-100", samples: formatting)
        report("statistics-2000", samples: statistics)
        report("period-layout", samples: periods)
        report("sidebar-layout", samples: resizing)

        let splitController = try #require(split.delegate as? NSSplitViewController)
        let sidebar = try #require(splitController.splitViewItems.first)
        let period = navigation.period
        for _ in 0..<4 {
            let wasCollapsed = sidebar.isCollapsed
            splitController.toggleSidebar(nil)
            try await Task.sleep(for: .milliseconds(400))
            hosting.view.layoutSubtreeIfNeeded()
            #expect(sidebar.isCollapsed != wasCollapsed)
            #expect(navigation.period == period)
            #expect(controller.snapshot == snapshot)
        }
    }

    private func measure(_ work: () -> Void) -> Double {
        let start = ContinuousClock.now
        work()
        let elapsed = start.duration(to: .now).components
        return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
    }

    private func report(_ name: String, samples: [Double]) {
        let sorted = samples.sorted()
        print("PERF \(name) median=\(sorted[sorted.count / 2])ms p95=\(sorted[Int(Double(sorted.count - 1) * 0.95)])ms max=\(sorted.last!)ms")
    }

    private func splitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        return view.subviews.lazy.compactMap { splitView(in: $0) }.first
    }
}
