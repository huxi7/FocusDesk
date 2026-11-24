/**
 * [INPUT]: 依赖提醒样本、时长排版、浮窗布局与内存示例控制器。
 * [OUTPUT]: 验证样本、关闭动作、时长排版、试播计时状态和收工卡尺寸。
 * [POS]: 尺寸检查使用原生宿主离屏测量，不显示窗口。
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

    @Test("四个样本的种类与引擎产出的提醒一致")
    func sampleKinds() {
        #expect(ReminderSample.allCases.count == 4)
        #expect(ReminderSample.startSuggested.kind == .start)
        #expect(ReminderSample.startBlank.kind == .start)
        #expect(ReminderSample.pause.kind == .pause)
        #expect(ReminderSample.wrapUp.kind == .wrapUp)
        for sample in ReminderSample.allCases {
            #expect(sample.prompt(now: now, sessionTitle: "线性代数").kind == sample.kind)
        }
    }

    @Test("开工和暂停点叉表示稍后，收工点叉结束当天提醒")
    func sampleCloseActions() {
        for sample in ReminderSample.allCases {
            let prompt = sample.prompt(now: now, sessionTitle: "线性代数")
            #expect(prompt.closeAction == (sample.kind == .wrapUp ? .dismiss : .snooze))
            #expect(!prompt.detail.contains("次提醒"))
        }
    }

    @Test("开工与暂停样本从过去的时刻起计数；收工样本不计数，也没有动作")
    func sampleCountingOrigin() throws {
        for sample in ReminderSample.allCases where sample != .wrapUp {
            let prompt = sample.prompt(now: now, sessionTitle: "线性代数")
            let since = try #require(prompt.since, "\(sample.rawValue) 需要计数起点")
            #expect(since < now)
            #expect((prompt.stakes != nil) == (sample.kind == .pause))
            #expect(prompt.actions.isEmpty == (sample == .startBlank))
        }
        let wrapUp = ReminderSample.wrapUp.prompt(now: now, sessionTitle: "线性代数")
        #expect(wrapUp.since == nil)
        #expect(wrapUp.actions.isEmpty)
        #expect(wrapUp.stakes == nil)
        #expect(wrapUp.title == "距收工还有 15 分钟")
        #expect(wrapUp.detail == "计划收工 23:30")
    }

    @Test("开工样本可留空或预填事项，暂停样本写出事项名")
    func sampleTitlesAndActions() {
        let pause = ReminderSample.pause.prompt(now: now, sessionTitle: "线性代数")
        #expect(pause.title.contains("线性代数"))
        #expect(pause.actions == [.resume, .end])
        let suggested = ReminderSample.startSuggested.prompt(now: now, sessionTitle: "线性代数")
        #expect(suggested.actions == [.start(title: "线性代数")])
        let blank = ReminderSample.startBlank.prompt(now: now, sessionTitle: "线性代数")
        #expect(blank.actions.isEmpty, "无建议事项时不带开始动作")
    }

    @Test("收工浮窗宽度随内容变化，计时浮窗仍使用固定宽度")
    func wrapUpFitsItsContent() throws {
        _ = NSApplication.shared
        let workspace = try PreviewWorkspace()
        func size(for prompt: ReminderPrompt) -> NSSize {
            let state = StatusPanelState()
            state.present(prompt)
            let content = MenuPanel(controller: workspace.controller, navigation: workspace.navigation, statusState: state)
            let host = StatusPanelContainer(content: AnyView(content))
            return host.hosting.sizeThatFits(in: NSSize(width: 360, height: 750))
        }
        let singleDigit = size(for: ReminderPresentation.wrapUp(id: UUID(), clock: "23:30", remaining: 9 * 60))
        let tripleDigit = size(for: ReminderPresentation.wrapUp(id: UUID(), clock: "23:30", remaining: 120 * 60))
        let opening = size(for: ReminderSample.startBlank.prompt(now: now, sessionTitle: ReminderSample.sessionTitle))
        #expect(singleDigit.width > 0 && singleDigit.width < tripleDigit.width)
        #expect(tripleDigit.width < opening.width)
        #expect(opening.width == 360)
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

    @Test("收工试播保留原计时与事项草稿")
    func previewPreparesIdleForWrapUp() throws {
        let controller = try PreviewWorkspace().controller
        #expect(ReminderPreview.prepare(controller, for: .pause))
        let snapshot = controller.snapshot
        controller.draftTitle = "保留草稿"
        #expect(ReminderPreview.prepare(controller, for: .wrapUp))
        #expect(controller.snapshot == snapshot)
        #expect(controller.draftTitle == "保留草稿")
    }
}

// MARK: - 离屏渲染

@Suite("提醒与节奏渲染")
@MainActor
struct ReminderRenderTests {
    @Test("渲染四种提醒主体、提醒模式浮窗与节奏悬停态",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderReminderAndRhythm() async throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"]))
        for sample in ReminderSample.allCases {
            for scheme in [ColorScheme.light, .dark] {
                let prompt = sample.prompt(now: .now, sessionTitle: ReminderSample.sessionTitle)
                let header = Group {
                    if sample.kind == .wrapUp {
                        WrapUpReminderCard(prompt: prompt, close: {})
                    } else {
                        MenuReminderHeader(prompt: prompt, action: { _ in })
                            .padding(FocusDesign.PanelSpace.edge).frame(width: 360)
                    }
                }
                try await render(header, scheme: scheme,
                                 to: output.appendingPathComponent("reminder-\(sample)-\(scheme == .light ? "light" : "dark").png"))
            }
        }
        // 提醒模式的整张浮窗：示例工作区承接开始表单。
        let workspace = try PreviewWorkspace()
        for (width, scheme, name) in [(740.0, ColorScheme.light, "wide"), (420.0, .dark, "narrow")] {
            try await render(ReminderPreview(workspace: workspace).frame(width: width), scheme: scheme,
                             to: output.appendingPathComponent("reminder-gallery-\(name).png"))
        }
        for sample in [ReminderSample.startSuggested, .startBlank, .pause, .wrapUp] {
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
