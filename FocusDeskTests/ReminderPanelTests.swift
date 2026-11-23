/**
 * [INPUT]: 依赖 ReminderSample 的固定提醒、HeroDuration 的大号时长排版、MenuReminderHeader 的小标题、
 *          ReminderPreview 的试播准备与 PreviewWorkspace 的内存示例控制器。
 * [OUTPUT]: 验证五种提醒样本的种类、计数起点、动作与颜色等级；验证数字与单位的排版分界、三种提醒的小标题、
 *           试播前把示例计时调整到暂停或空闲。
 * [POS]: 提醒浮窗聚焦形态的值层契约。只验证值与纯函数，不渲染 MenuPanel，不创建窗口。
 *        引擎产出的提醒内容由 ReminderEngineTests 验证；浮窗的焦点与收起由 StatusItemNativeTests 验证。
 *        示例控制器使用内存 SQLite，不进入业务工作区。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("提醒浮窗")
@MainActor
struct ReminderPanelTests {
    private let now = testDate("2026-11-20T08:00:00Z")

    // MARK: - 提醒样本

    @Test("五个样本的种类与引擎产出的提醒一致")
    func sampleKinds() {
        #expect(ReminderSample.allCases.count == 5)
        #expect(ReminderSample.startSuggested.kind == .start)
        #expect(ReminderSample.startBlank.kind == .start)
        #expect(ReminderSample.startCritical.kind == .start)
        #expect(ReminderSample.pause.kind == .pause)
        #expect(ReminderSample.wrapUp.kind == .wrapUp)
        for sample in ReminderSample.allCases {
            #expect(sample.prompt(now: now, sessionTitle: "线性代数").kind == sample.kind)
        }
    }

    @Test("开工与暂停样本从过去的时刻起计数；收工样本不计数，也没有动作")
    func sampleCountingOrigin() throws {
        for sample in ReminderSample.allCases where sample != .wrapUp {
            let prompt = sample.prompt(now: now, sessionTitle: "线性代数")
            let since = try #require(prompt.since, "\(sample.rawValue) 需要计数起点")
            #expect(since < now)
            #expect(prompt.stakes != nil)
            #expect(!prompt.actions.isEmpty)
        }
        let wrapUp = ReminderSample.wrapUp.prompt(now: now, sessionTitle: "线性代数")
        #expect(wrapUp.since == nil)
        #expect(wrapUp.actions.isEmpty)
        #expect(wrapUp.stakes == nil)
    }

    @Test("保底告急样本为红色等级，其余样本保持橙色；暂停样本的标题写出事项名")
    func sampleSeverityAndTitle() {
        for sample in ReminderSample.allCases {
            let prompt = sample.prompt(now: now, sessionTitle: "线性代数")
            #expect(prompt.severity == (sample == .startCritical ? .critical : .attention))
        }
        let pause = ReminderSample.pause.prompt(now: now, sessionTitle: "线性代数")
        #expect(pause.title.contains("线性代数"))
        #expect(pause.actions == [.resume, .end])
        let suggested = ReminderSample.startSuggested.prompt(now: now, sessionTitle: "线性代数")
        #expect(suggested.actions == [.start(title: "线性代数"), .snooze])
        let blank = ReminderSample.startBlank.prompt(now: now, sessionTitle: "线性代数")
        #expect(blank.actions == [.open, .snooze], "无建议事项时不带开始动作")
    }

    // MARK: - 大号时长

    @Test("钟点时长的数字与冒号同为数字字号，不带次要色")
    func heroDurationKeepsColonWithDigits() {
        let styled = HeroDuration.styled("20:14")
        #expect(String(styled.characters) == "20:14")
        #expect(pieces(styled, secondary: true).isEmpty, "冒号不是单位")
        #expect(pieces(styled, secondary: false) == "20:14")
        #expect(styled.runs.count == 1, "五个字符的属性完全相同")
        let digitFont = Font.system(size: HeroDuration.panelDigitSize, weight: .medium, design: .rounded).monospacedDigit()
        for run in styled.runs { #expect(run.swiftUI.font == digitFont) }
    }

    @Test("文字时长的单位缩小并退为次要色，数字保持原色")
    func heroDurationDimsUnits() {
        let styled = HeroDuration.styled("5 小时 36 分", digitSize: HeroDuration.cardDigitSize)
        #expect(String(styled.characters) == "5 小时 36 分")
        #expect(pieces(styled, secondary: false) == "536")
        #expect(pieces(styled, secondary: true) == " 小时  分", "空格随单位一起缩小")
        let unitFont = Font.system(size: (HeroDuration.cardDigitSize * HeroDuration.unitRatio).rounded(), weight: .medium)
        for run in styled.runs where run.swiftUI.foregroundColor == Color.secondary {
            #expect(run.swiftUI.font == unitFont)
        }
    }

    /// 按是否带次要色拼出对应的字符。
    private func pieces(_ styled: AttributedString, secondary: Bool) -> String {
        styled.runs.reduce(into: "") { result, run in
            let color = run.swiftUI.foregroundColor
            guard secondary ? color == Color.secondary : color == nil else { return }
            result += String(styled[run.range].characters)
        }
    }

    // MARK: - 提醒主体

    @Test("小标题只陈述提醒的种类")
    func captions() {
        #expect(MenuReminderHeader.caption(.start) == "还没开始专注")
        #expect(MenuReminderHeader.caption(.pause) == "暂停已持续")
        #expect(MenuReminderHeader.caption(.wrapUp) == "临近收工")
    }

    // MARK: - 试播准备

    @Test("试播暂停提醒前示例计时进入暂停；试播开工提醒前回到空闲并清空事项名")
    func previewPreparesSampleSession() throws {
        let workspace = try PreviewWorkspace()
        let controller = workspace.controller
        #expect(controller.currentSession == nil)

        #expect(ReminderPreview.prepare(controller, for: .pause))
        #expect(controller.currentSession?.status == .paused)
        #expect(controller.currentSession?.title == ReminderSample.sessionTitle)
        // 已经暂停时再次准备，不新建记录。
        let sessionCount = controller.snapshot.sessions.count
        #expect(ReminderPreview.prepare(controller, for: .pause))
        #expect(controller.snapshot.sessions.count == sessionCount)
        #expect(controller.currentSession?.status == .paused)

        controller.draftTitle = "残留的事项名"
        #expect(ReminderPreview.prepare(controller, for: .start))
        #expect(controller.currentSession == nil)
        #expect(controller.draftTitle.isEmpty)
        #expect(controller.errorMessage == nil)
    }

    @Test("试播收工提醒前同样结束示例计时")
    func previewPreparesIdleForWrapUp() throws {
        let controller = try PreviewWorkspace().controller
        #expect(ReminderPreview.prepare(controller, for: .pause))
        #expect(ReminderPreview.prepare(controller, for: .wrapUp))
        #expect(controller.currentSession == nil)
        #expect(controller.draftTitle.isEmpty)
    }
}

// MARK: - 离屏渲染

@Suite("提醒与节奏渲染")
@MainActor
struct ReminderRenderTests {
    @Test("渲染五种提醒主体、提醒模式浮窗与节奏悬停态",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderReminderAndRhythm() async throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"]))
        for sample in ReminderSample.allCases {
            for scheme in [ColorScheme.light, .dark] {
                let header = MenuReminderHeader(prompt: sample.prompt(now: Date(), sessionTitle: ReminderSample.sessionTitle),
                                                action: { _ in })
                    .padding(FocusDesign.PanelSpace.edge).frame(width: 360)
                try await render(header, scheme: scheme,
                                 to: output.appendingPathComponent("reminder-\(sample)-\(scheme == .light ? "light" : "dark").png"))
            }
        }
        // 提醒模式的整张浮窗：示例工作区承接开始表单。
        let workspace = try PreviewWorkspace()
        for sample in [ReminderSample.startSuggested, .pause] {
            ReminderPreview.prepare(workspace.controller, for: sample.kind)
            let state = StatusPanelState()
            state.present(sample.prompt(now: Date(), sessionTitle: ReminderSample.sessionTitle))
            let panel = MenuPanel(controller: workspace.controller, navigation: workspace.navigation, statusState: state)
            try await render(panel, scheme: .light, to: output.appendingPathComponent("reminder-panel-\(sample).png"))
        }
        // 节奏：示例工作区的分类带颜色；悬停第二天的第一段。
        let fresh = try PreviewWorkspace()
        let snapshot = fresh.controller.snapshot
        let now = fresh.controller.now
        let summary = ReviewSummary(snapshot: snapshot, period: .recent, filter: .all, now: now)
        let insights = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
        let target = try #require(insights.spans.first { $0.id.day == summary.days[1].date })
        for scheme in [ColorScheme.light, .dark] {
            let rhythm = ReviewRhythm(summary: summary, insights: insights, snapshot: snapshot,
                                      boundary: DayBoundary(snapshot), initialHover: target.id) { _, _ in }
                .groupBoxStyle(FocusGroupBoxStyle()).frame(width: 760).padding(24)
            try await render(rhythm, scheme: scheme,
                             to: output.appendingPathComponent("rhythm-hover-\(scheme == .light ? "light" : "dark").png"))
        }
    }

    private func render<Content: View>(_ content: Content, scheme: ColorScheme, to url: URL) async throws {
        let hosting = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor))
            .transaction { $0.disablesAnimations = true }
            .environment(\.colorScheme, scheme).environment(\.locale, Locale(identifier: "zh_CN")))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        for _ in 0..<2 {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
            window.setContentSize(hosting.fittingSize)
        }
        hosting.layoutSubtreeIfNeeded()
        let image = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: image)
        try #require(image.representation(using: .png, properties: [:])).write(to: url)
    }
}
