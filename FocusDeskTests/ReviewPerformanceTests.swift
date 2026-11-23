/**
 * [INPUT]: 依赖真实工作台、AppKit 布局与隔离的长期记录。
 * [OUTPUT]: 验证格式器复用、原生侧栏按钮与动画；显式测量首屏、主线程延迟与交互耗时。
 * [POS]: 性能回归入口；所有窗口固定在屏幕外，不激活应用。同机同配置比较主线程耗时。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("回顾交互性能", .serialized)
@MainActor
struct ReviewPerformanceTests {
    /// 原生窗口仍参与布局与排序，所有尺寸变化都保持在显示器之外。
    private static let offscreenOrigin = NSPoint(x: -40_000, y: -40_000)

    @Test("隔离宿主取消自动回屏，且不能取得用户焦点")
    func offscreenHostStaysIsolated() {
        _ = NSApplication.shared
        let window = ReviewPerformanceWindow(contentRect: NSRect(origin: Self.offscreenOrigin, size: NSSize(width: 980, height: 680)),
                                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for width in [780.0, 980.0, 1200.0] {
            window.setFrame(NSRect(origin: Self.offscreenOrigin, size: NSSize(width: width, height: 700)), display: false)
            #expect(window.frame.origin == Self.offscreenOrigin)
            #expect(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })
        }
        #expect(!window.canBecomeKey && !window.canBecomeMain)
    }

    @Test("屏幕外原生窗口连续缩放与侧栏动画采样", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_LIVE_RESIZE"] != nil))
    func liveWindowResize() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let workspace = try PreviewWorkspace()
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let navigation = workspace.navigation
        let content = WorkbenchView(controller: workspace.controller, plan: workspace.plan,
                                    backup: try BackupService(directory: directory), navigation: navigation)
        let window = ReviewPerformanceWindow(contentRect: NSRect(origin: Self.offscreenOrigin, size: NSSize(width: 980, height: 680)),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        let hosting = NSHostingController(rootView: content)
        window.contentViewController = hosting
        try #require(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) }, "隔离失败时禁止呈现")
        window.orderFrontRegardless()
        defer { window.contentViewController = nil; window.close() }
        hosting.view.layoutSubtreeIfNeeded()
        let split = try #require(splitView(in: hosting.view))
        let controller = try #require(split.delegate as? NSSplitViewController)
        let sidebar = try #require(controller.splitViewItems.first { $0.behavior == .sidebar })
        print("LIVE pid=\(ProcessInfo.processInfo.processIdentifier)")
        for (name, page) in [("overview", WorkbenchPage.overview), ("preview", .preview), ("settings", .settings)] {
            navigation.page = page
            try await Task.sleep(for: .milliseconds(300))
            var resizeTimes: [Double] = []
            var intervals: [Double] = []
            var previous = Date()
            for index in 0..<150 {
                let phase = Double(index % 75) / 74
                let width = index < 75 ? 780 + phase * 420 : 1200 - phase * 420
                let start = Date()
                intervals.append(start.timeIntervalSince(previous) * 1000)
                previous = start
                window.setFrame(NSRect(origin: Self.offscreenOrigin, size: NSSize(width: width, height: 700)), display: true)
                hosting.view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                resizeTimes.append(Date().timeIntervalSince(start) * 1000)
                try await Task.sleep(for: .milliseconds(8))
            }
            reportPerformance("live-\(name)-resize", samples: resizeTimes)
            reportPerformance("live-\(name)-interval", samples: Array(intervals.dropFirst()))
            let p95 = resizeTimes.sorted()[Int(Double(resizeTimes.count - 1) * 0.95)]
            #expect(p95 < 1_000 / 60, "原生窗口布局 P95 应在 60 Hz 的一帧预算内：\(name) \(p95)ms")
            #expect(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) }, "测试窗口不得进入任何显示器")
            window.setContentSize(NSSize(width: 980, height: 680))
            for cycle in 0..<4 {
                var frameGaps: [Double] = []
                var widths: [CGFloat] = []
                var last = Date()
                controller.toggleSidebar(nil)
                let start = Date()
                while Date().timeIntervalSince(start) < 0.65 {
                    try await Task.sleep(for: .milliseconds(8))
                    let now = Date()
                    frameGaps.append(now.timeIntervalSince(last) * 1000)
                    last = now
                    widths.append(split.arrangedSubviews[0].frame.width)
                }
                reportPerformance("live-\(name)-sidebar-\(cycle)", samples: frameGaps)
                print("LIVE widths=\(Set(widths.map { Int($0) }).count) collapsed=\(sidebar.isCollapsed)")
            }
        }
    }

    @Test("概览与预览的首屏和主线程响应基准", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_PERFORMANCE"] != nil))
    func pageEntry() async throws {
        _ = NSApplication.shared
        let workspace = try PreviewWorkspace()
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let navigation = workspace.navigation
        navigation.page = .settings
        let content = WorkbenchView(controller: workspace.controller, plan: workspace.plan,
                                    backup: try BackupService(directory: directory), navigation: navigation)
        let window = ReviewPerformanceWindow(contentRect: NSRect(origin: Self.offscreenOrigin, size: NSSize(width: 980, height: 650)),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingController(rootView: content)
        window.contentViewController = hosting
        defer { window.contentViewController = nil; window.close() }
        hosting.view.layoutSubtreeIfNeeded()
        for page in [WorkbenchPage.overview, .preview, .overview, .preview] {
            let entry = measureMilliseconds {
                navigation.page = page
                hosting.view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            var latency: [Double] = []
            for _ in 0..<50 {
                let start = Date()
                try await Task.sleep(for: .milliseconds(10))
                latency.append(max(0, Date().timeIntervalSince(start) * 1000 - 10))
            }
            print("ENTRY \(page) first-layout=\(entry)ms")
            reportPerformance("\(page)-main-thread-delay", samples: latency)
        }
    }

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
        let window = ReviewPerformanceWindow(contentRect: NSRect(origin: Self.offscreenOrigin, size: NSSize(width: 900, height: 650)),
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
                    // 屏幕外窗口可被系统跳过动画帧；只在真实可见时验证逐帧宽度。
                    // 无论是否取动画帧，按钮身份、约束动画配置与收放终态都必须成立。
                    if window.occlusionState.contains(.visible) {
                        #expect(Set(animationWidths.map { Int($0.rounded()) }).count > 2, "过渡期间保留侧栏宽度动画")
                    }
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
        let window = ReviewPerformanceWindow(contentRect: NSRect(origin: Self.offscreenOrigin, size: NSSize(width: 980, height: 720)),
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
            formatting.append(measureMilliseconds {
                for offset in 0..<100 {
                    _ = FocusPresentation.dayLabel(now.addingTimeInterval(Double(offset) * 60), timeZone: zone, format: "M/d HH:mm")
                }
            })
            statistics.append(measureMilliseconds {
                let summary = ReviewSummary(snapshot: snapshot, period: .recent, filter: .all, now: now)
                let insights = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
                #expect(insights.segmentCount > 0)
            })
            periods.append(measureMilliseconds {
                navigation.period = ReviewPeriod.allCases[index % ReviewPeriod.allCases.count]
                hosting.view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            })
            try await Task.sleep(for: .milliseconds(20))
        }
        let split = try #require(splitView(in: hosting.view))
        for index in 0..<48 {
            resizing.append(measureMilliseconds {
                split.setPosition(CGFloat(140 + index % 24 * 3), ofDividerAt: 0)
                hosting.view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            })
            try await Task.sleep(for: .milliseconds(20))
        }
        reportPerformance("format-100", samples: formatting)
        reportPerformance("statistics-2000", samples: statistics)
        reportPerformance("period-layout", samples: periods)
        reportPerformance("sidebar-layout", samples: resizing)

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

    private func splitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        return view.subviews.lazy.compactMap { splitView(in: $0) }.first
    }
}

/// macOS 默认把普通窗口拉回可见屏幕。隔离宿主只取消这条自动定位规则。
private final class ReviewPerformanceWindow: NSWindow {
    private static let origin = NSPoint(x: -40_000, y: -40_000)
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        NSRect(origin: Self.origin, size: frameRect.size)
    }
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(NSRect(origin: Self.origin, size: frameRect.size), display: flag)
    }
    override func setFrameOrigin(_ point: NSPoint) { super.setFrameOrigin(Self.origin) }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
