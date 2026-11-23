/**
 * [INPUT]: 依赖 RitualPanelHost 与 RitualPanelState、RitualPanel 与 RitualWording、TodayGoalPanel 的收束入口判定，
 *          以及隔离计时测试设施、AppKit 与 PanelChromeCapture 的真实合成验收。
 * [OUTPUT]: 验证仪式面板的非激活呈现、同日更新事实与换日重建呈现身份、让位与恢复、收束的三条出口、收起条件、定位、
 *           面板文案、试播隔离与恢复，以及“收束今天”入口的显示条件。面板没有输入，回调只收到统计日。
 * [POS]: 默认用例把面板放在屏幕外，不取得焦点，不出现在用户眼前。
 *        真实焦点用例需要 FOCUSDESK_STATUS_GUI_TESTS；内容截图需要 FOCUSDESK_RENDER_DIR。
 *        玻璃合成截图需要 FOCUSDESK_RITUAL_RENDER_DIR，覆盖未激活与取得焦点后，只捕获测试面板与测试背景。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("日结束仪式面板", .serialized)
@MainActor
struct RitualPanelTests {
    /// 屏幕外的可用区域。面板照常上屏排序，但不出现在任何显示器上。
    private static let offscreen = NSRect(x: -30_000, y: -30_000, width: 1440, height: 875)
    private static let offscreenAnchor = NSRect(x: offscreen.maxX - 300, y: offscreen.maxY, width: 40, height: 24)

    @Test("仪式外壳浅深色合成验收", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RITUAL_RENDER_DIR"] != nil))
    func renderHostChrome() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RITUAL_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let host = RitualPanelHost(anchor: { nil }, isBlocked: { false })
            defer { host.stop() }
            host.panel.appearance = NSAppearance(named: appearance)
            host.presentPreview(RitualSample.floor.summary(on: day("2026-11-14")))
            try await captureHost(host.panel, name: "\(name)-inactive", output: output)
            #expect(!host.panel.isKeyWindow)
            host.panel.requestInput()
            try await Task.sleep(for: .milliseconds(150))
            try #require(host.panel.isKeyWindow)
            host.panel.makeFirstResponder(host.panel)
            try await captureHost(host.panel, name: "\(name)-key", output: output)
            host.presentPreview(RitualSample.record.summary(on: day("2026-11-14")))
            try await Task.sleep(for: .milliseconds(100))
            try #require(host.panel.isKeyWindow)
            try await captureHost(host.panel, name: "\(name)-key-resized", output: output)
            host.finishPreview()
            host.presentPreview(RitualSample.started.summary(on: day("2026-11-14")))
            host.panel.requestInput()
            try await Task.sleep(for: .milliseconds(100))
            try #require(host.panel.isKeyWindow)
            try await captureHost(host.panel, name: "\(name)-reopened", output: output)
        }
    }

    private func captureHost(_ panel: NSPanel, name: String, output: URL) async throws {
        try await PanelChromeCapture.capture(panel, to: output.appendingPathComponent("ritual-host-\(name).png"))
    }

    // MARK: - 呈现与焦点

    @Test("仪式沿用主浮窗的全尺寸玻璃与阴影，重复试播不叠加外框")
    func contentMatchesGlass() async throws {
        let host = makeHost()
        defer { host.stop() }
        for sample in RitualSample.allCases + RitualSample.allCases {
            host.presentPreview(sample.summary(on: day("2026-11-14")))
            try await Task.sleep(for: .milliseconds(100))
            let container = try #require(host.panel.contentViewController as? StatusPanelContainer)
            container.view.layoutSubtreeIfNeeded()
            let content = container.hosting.view
            #expect(host.panel.hasShadow && host.panel.styleMask.contains(.fullSizeContentView))
            #expect(abs(host.panel.frame.width - RitualPanel.width) < 1, "窗口与正文同宽，不增加透明外框")
            #expect(content.frame.origin == .zero)
            #expect(abs(content.frame.height - host.panel.frame.height) < 1)
            #expect(!containsAppKitGlass(in: content), "不在 SwiftUI 玻璃外叠加另一层玻璃")
            let bounds = container.view.bounds
            for x in [CGFloat(2), bounds.maxX - 2] {
                for y in [CGFloat(2), bounds.maxY - 2] {
                    #expect(container.view.hitTest(NSPoint(x: x, y: y)) == nil, "四个圆角外不截获点击")
                }
            }
            #expect(container.view.hitTest(NSPoint(x: bounds.midX, y: bounds.midY)) != nil)
        }
    }

    @Test("呈现后面板可见，不是 key，也不能成为 key；点击面板外不收起")
    func presentsWithoutFocus() throws {
        let host = makeHost()
        defer { host.stop() }
        let keyWindow = NSApp.keyWindow
        #expect(!host.isVisible && host.day == nil)

        host.presentRitual(sample(day: "2026-11-10"))
        #expect(host.isVisible)
        #expect(host.day == day("2026-11-10"))
        #expect(!host.panel.canBecomeKey && !host.panel.canBecomeMain)
        #expect(!host.panel.isKeyWindow)
        #expect(NSApp.keyWindow === keyWindow, "呈现不改变原有的 key 窗口")
        #expect(host.panel.identifier?.rawValue == "ritual.panel")
        #expect(host.panel.title.hasSuffix("日结束仪式"))

        // 直接检查透明余量的命中边界，不发送合成鼠标事件。
        #expect(host.panel.contentView?.hitTest(NSPoint(x: -2, y: -2)) == nil)
        #expect(host.panel.onOutsideClick == nil, "面板外没有收束回调")

        // 用户点击面板后，面板才允许成为 key。这里只放开资格，不真的夺取键盘。
        host.panel.allowsInput = true
        #expect(host.panel.canBecomeKey)
    }

    /// 屏幕外的窗口不能成为 key，这个用例把面板放在主屏幕右上角，约半秒内可见并取得键盘。
    @Test("用户点进面板后取得焦点；持有键盘的面板不让位，也不被条件消失收起",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_STATUS_GUI_TESTS"] == "1"))
    func takesFocusOnRequest() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        var blocked = false
        let host = RitualPanelHost(anchor: { nil }, isBlocked: { blocked })
        defer { host.stop() }
        let initiallyActive = app.isActive
        host.presentRitual(sample(day: "2026-11-10"))
        try await Task.sleep(for: .milliseconds(150))
        #expect(host.isVisible && !host.panel.isKeyWindow)
        #expect(app.isActive == initiallyActive, "呈现不激活应用")
        let screen = try #require(NSScreen.main).visibleFrame
        #expect(screen.contains(host.panel.frame))

        host.panel.requestInput()
        try await Task.sleep(for: .milliseconds(150))
        #expect(host.panel.canBecomeKey && host.panel.isKeyWindow)

        blocked = true
        host.presentRitual(sample(day: "2026-11-10", hours: 3))
        #expect(host.isVisible && host.state.summary?.total == hours(3), "持有键盘的面板不让位，事实照常更新")
        host.dismissRitual()
        #expect(host.isVisible, "持有键盘的面板不被条件消失收起")
    }

    // MARK: - 同日更新与换日

    @Test("同一统计日再次呈现只更新事实，呈现身份、位置与键盘资格不变；另一个统计日重建呈现身份")
    func updatesFactsAndRebuildsIdentityOnNewDay() {
        let host = makeHost()
        defer { host.stop() }
        host.presentRitual(sample(day: "2026-11-10", hours: 2))
        let identity = host.state.presentationID
        let frame = host.panel.frame

        host.presentRitual(sample(day: "2026-11-10", hours: 3))
        #expect(host.state.summary?.total == hours(3))
        #expect(host.state.presentationID == identity, "同日不重建内容")
        #expect(host.panel.frame == frame)
        #expect(host.isVisible && !host.panel.canBecomeKey)

        host.presentRitual(sample(day: "2026-11-11", hours: 1))
        #expect(host.day == day("2026-11-11"))
        #expect(host.state.presentationID != identity, "换日后内容重建，进度环重新画起")
        #expect(host.isVisible)
    }

    @Test("状态只有事实：换日返回 true 并重建呈现身份；恢复暂停的事实也重建；清除后不持有统计日")
    func stateTracksDayAndIdentity() {
        let state = RitualPanelState()
        #expect(state.summary == nil && state.day == nil)
        #expect(state.present(sample(day: "2026-11-10", hours: 2)))
        let first = state.presentationID
        #expect(!state.present(sample(day: "2026-11-10", hours: 3)))
        #expect(state.presentationID == first && state.summary?.total == hours(3))

        #expect(state.present(sample(day: "2026-11-11")))
        let second = state.presentationID
        #expect(second != first && state.day == day("2026-11-11"))

        let suspended = sample(day: "2026-11-10")
        state.restore(suspended)
        #expect(state.summary == suspended && state.presentationID != second)

        state.clear()
        #expect(state.summary == nil && state.day == nil)
        #expect(state.present(suspended), "清除后的再次呈现按新的一天对待")
    }

    // MARK: - 让位

    @Test("日常浮窗或提醒浮窗可见时不显示；已显示的面板让位并保留事实与呈现身份，放行后原样恢复")
    func yieldsToOtherPanels() {
        var blocked = true
        let host = RitualPanelHost(anchor: { Self.offscreenAnchor }, isBlocked: { blocked }, visibleFrame: { _ in Self.offscreen })
        defer { host.stop() }
        let summary = sample(day: "2026-11-10")
        host.presentRitual(summary)
        #expect(!host.isVisible && host.day == nil, "受阻时不显示，也不持有事实")

        blocked = false
        host.presentRitual(summary)
        #expect(host.isVisible)
        let identity = host.state.presentationID

        blocked = true
        host.presentRitual(summary)
        #expect(!host.isVisible, "不与其他浮窗叠放")
        #expect(host.day == day("2026-11-10") && host.state.summary == summary)

        blocked = false
        host.presentRitual(summary)
        #expect(host.isVisible && host.state.summary == summary)
        #expect(host.state.presentationID == identity, "让位不算换日，内容不重建")
        #expect(!host.panel.canBecomeKey, "恢复时仍以非激活方式出现")
    }

    // MARK: - 收束

    @Test("关闭、主按钮与 Esc 走同一条路：回调收到统计日，返回 true 才收起")
    func completesThroughOneExit() throws {
        let host = makeHost()
        defer { host.stop() }
        var received: [CalendarDay] = []
        var saves = false
        host.onCompleteRitual = { day in
            received.append(day)
            return saves
        }
        let summary = sample(day: "2026-11-10")
        host.presentRitual(summary)

        host.completeRitual()
        #expect(received == [day("2026-11-10")])
        #expect(host.isVisible && host.state.summary == summary, "保存失败时保留面板与事实")

        saves = true
        host.panel.onEscape?()
        #expect(received == [day("2026-11-10"), day("2026-11-10")], "Esc 直接收束")
        #expect(!host.isVisible && host.day == nil)

        host.completeRitual()
        #expect(received.count == 2, "已经收起的面板不再回调")
    }

    @Test("回调期间换成另一个统计日时，保留新的一天")
    func completionKeepsDayPresentedDuringCallback() {
        let host = makeHost()
        defer { host.stop() }
        let next = sample(day: "2026-11-11")
        host.onCompleteRitual = { _ in
            host.presentRitual(next)
            return true
        }
        host.presentRitual(sample(day: "2026-11-10"))
        host.completeRitual()
        #expect(host.isVisible && host.state.summary == next)
    }

    @Test("没有回调时直接收起；真实控制器保存失败时保留面板，成功后账本前进")
    func completesAgainstController() throws {
        let bare = makeHost()
        defer { bare.stop() }
        bare.presentRitual(sample(day: "2026-11-10"))
        bare.completeRitual()
        #expect(!bare.isVisible && bare.day == nil)

        let rig = try TestRig(now: testDate("2026-11-10T09:00:00Z"))
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.clock.advance(2 * 3600)
        try rig.controller.end()
        let host = makeHost()
        defer { host.stop() }
        host.onCompleteRitual = { day in
            do { try rig.controller.completeRitual(for: day) } catch { return false }
            return true
        }
        let snapshot = rig.controller.snapshot
        let summary = RitualSummary(snapshot: snapshot, history: FocusHistory(snapshot: snapshot, now: rig.controller.now),
                                    day: day("2026-11-10"), now: rig.controller.now)
        host.presentRitual(summary)

        rig.store.failSaves = true
        host.completeRitual()
        #expect(host.isVisible && host.state.summary == summary)
        #expect(rig.controller.snapshot.ritualState.lastRitualDay == nil)

        rig.store.failSaves = false
        host.completeRitual()
        #expect(!host.isVisible)
        #expect(rig.controller.snapshot.ritualState.lastRitualDay == day("2026-11-10"))
        #expect(rig.store.snapshot == rig.controller.snapshot)
    }

    /// 持有键盘的面板不被收走，见需要真实焦点的 takesFocusOnRequest。
    @Test("仪式条件消失：没有持有键盘的面板收起，不调用收束回调；停止后清空")
    func dismissClosesPanelWithoutKeyboard() {
        let host = makeHost()
        defer { host.stop() }
        var completions = 0
        host.onCompleteRitual = { _ in completions += 1; return true }
        host.dismissRitual()
        host.presentRitual(sample(day: "2026-11-10"))
        #expect(!host.panel.isKeyWindow)
        host.dismissRitual()
        #expect(!host.isVisible && host.day == nil)
        #expect(completions == 0, "条件消失不等于收束")

        host.presentRitual(sample(day: "2026-11-10"))
        #expect(host.isVisible)
        host.stop()
        #expect(!host.isVisible && host.day == nil, "停止后收起并清空")
    }

    // MARK: - 开发试播

    @Test("试播让位后恢复；重播同日重建呈现身份；关闭不调用真实回调，结束后还原真实事实")
    func previewLifecycleRestoresRealRitual() {
        var blocked = false
        let host = RitualPanelHost(anchor: { Self.offscreenAnchor }, isBlocked: { blocked }, visibleFrame: { _ in Self.offscreen })
        defer { host.stop() }
        var completions = 0
        var previewEnds = 0
        host.onCompleteRitual = { _ in completions += 1; return true }
        host.onPreviewEnd = { previewEnds += 1 }
        let real = sample(day: "2026-11-10")
        host.presentRitual(real)
        let preview = RitualSample.floor.summary(on: real.day)
        host.presentPreview(preview)
        let firstID = host.state.presentationID
        host.presentRitual(real)
        #expect(host.state.summary == preview, "同日真实事实也不能覆盖试播")
        host.dismissRitual()
        #expect(host.isVisible && host.state.summary == preview, "真实求值不收走试播")
        host.presentPreview(preview)
        #expect(host.state.presentationID != firstID && host.state.summary == preview)
        blocked = true
        host.refreshPreviewVisibility()
        #expect(!host.isVisible && host.isPreviewing)
        blocked = false
        host.refreshPreviewVisibility()
        #expect(host.isVisible)
        host.completeRitual()
        #expect(!host.isPreviewing && host.isVisible)
        #expect(host.state.summary == real)
        #expect(completions == 0 && previewEnds == 1, "试播关闭只收起，不收束真实的一天")
    }

    @Test("四种仪式样本的日期、分类合计、等级与纪录来自一致历史")
    func previewSamplesAreConsistent() {
        let today = day("2026-11-12")
        for sample in RitualSample.allCases {
            let summary = sample.summary(on: today)
            #expect(summary.categories.reduce(0) { $0 + $1.seconds } == summary.total)
            #expect(summary.categories.allSatisfy { $0.categoryID != nil && $0.colorToken != nil }, "示例不出现未分类")
            #expect(summary.categories.count == (sample == .started ? 1 : 2))
            #expect(summary.progress == min(1, summary.measured / summary.targetSeconds))
            #expect(summary.isMakeup == (sample == .makeup))
            #expect(summary.day == (sample == .makeup ? today.adding(days: -1) : today))
            switch sample {
            case .floor, .makeup:
                #expect(summary.level == .floor && summary.recordNote == nil && summary.streakDays != nil)
            case .record:
                #expect(summary.level == .goal && summary.recordNote == .newRecord)
            case .started:
                #expect(summary.level == .started && summary.recordNote == nil && summary.streakDays == nil)
            }
        }
    }

    // MARK: - 定位

    @Test("有状态项位置时落在其下方；没有时落在右上角；都不超出可见区域")
    func anchorsBelowStatusItemOrTopRight() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let size = NSSize(width: 360, height: 420)
        let anchor = NSRect(x: 900, y: 875, width: 60, height: 24)
        let anchored = RitualPanelHost.frame(contentSize: size, anchor: anchor, visibleFrame: visible)
        #expect(visible.contains(anchored))
        #expect(anchored.size == size)
        #expect(anchored.midX == anchor.midX)
        #expect(anchored.maxY == anchor.minY - 4, "顶边贴在状态项下方")

        let edge = RitualPanelHost.frame(contentSize: size, anchor: NSRect(x: 1420, y: 875, width: 60, height: 24), visibleFrame: visible)
        #expect(visible.contains(edge) && edge.maxX == visible.maxX, "靠近屏幕右缘时收进可见区域")

        let fallback = RitualPanelHost.frame(contentSize: size, anchor: nil, visibleFrame: visible)
        #expect(visible.contains(fallback))
        #expect(fallback.maxX == visible.maxX - RitualPanelHost.cornerMargin)
        #expect(fallback.maxY == visible.maxY - 4)

        let tall = RitualPanelHost.frame(contentSize: NSSize(width: 360, height: 2000), anchor: nil, visibleFrame: visible)
        #expect(visible.contains(tall), "内容高于屏幕时不越界")
    }

    @Test("真实面板正文直接锚定状态项，窗口不增加透明外框")
    func panelFrameFollowsAnchor() {
        let host = makeHost()
        defer { host.stop() }
        host.presentRitual(sample(day: "2026-11-10"))
        let glass = host.panel.frame
        #expect(glass.width == RitualPanel.width)
        #expect(glass.height > 150 && glass.height < Self.offscreen.height)
        #expect(glass.midX == Self.offscreenAnchor.midX)
        #expect(glass.maxY == Self.offscreenAnchor.minY - 4)

        let cornered = RitualPanelHost(anchor: { nil }, isBlocked: { false }, visibleFrame: { _ in Self.offscreen })
        defer { cornered.stop() }
        cornered.presentRitual(sample(day: "2026-11-10"))
        let corner = cornered.panel.frame
        #expect(corner.maxX == Self.offscreen.maxX - RitualPanelHost.cornerMargin)
        #expect(corner.maxY == Self.offscreen.maxY - 4)
    }

    // MARK: - 文案

    @Test("面板文案只陈述事实：日期、差值、连续与纪录；缺席的事实不产生文字")
    func wordingStatesFacts() {
        var summary = sample(day: "2026-11-12", hours: 3)
        #expect(RitualWording.dateTitle(summary.day) == "11月12日 周四")
        #expect(RitualWording.makeupNote(summary) == nil)
        #expect(RitualWording.actionTitle(summary) == "收束今天")
        #expect(RitualWording.delta(summary) == nil && RitualWording.streak(summary) == nil && RitualWording.record(summary) == nil)

        summary.previousTotal = hours(1) + 40 * 60
        #expect(RitualWording.delta(summary) == "比前一天多 1时20分")
        summary.previousTotal = hours(3) + 40 * 60
        #expect(RitualWording.delta(summary) == "比前一天少 40分")
        summary.previousTotal = hours(3) + 20
        #expect(RitualWording.delta(summary) == "与前一天相同")

        summary.streakDays = 12
        #expect(RitualWording.streak(summary) == "连续第 12 天")
        summary.recordNote = .newRecord
        #expect(RitualWording.record(summary) == "新的单日纪录")
        summary.recordNote = .rank(2)
        #expect(RitualWording.record(summary) == "历史第 2 长的一天")

        summary.isMakeup = true
        #expect(RitualWording.makeupNote(summary) == "昨天")
        #expect(RitualWording.actionTitle(summary) == "收束昨天")

        // 所有文案都不含差距与评价。
        let texts = [RitualWording.delta(summary), RitualWording.streak(summary), RitualWording.record(summary),
                     RitualWording.actionTitle(summary), RitualWording.makeupNote(summary)].compactMap { $0 }
        for word in ["还差", "未达", "加油", "差距", "中断"] {
            #expect(!texts.contains { $0.contains(word) })
        }
    }

    @Test("分类不超过上限时逐行列出；超出时其余合并为其他，总量不变")
    func shareRowsFoldRemainder() {
        var summary = sample(day: "2026-11-12")
        summary.categories = shares(["数学": 7200, "英语": 3600, "开发": 1800, "阅读": 900])
        #expect(RitualWording.shareRows(summary).map(\.name) == ["数学", "英语", "开发", "阅读"])
        #expect(!RitualWording.shareRows(summary).contains { $0.isRemainder })

        summary.categories = shares(["数学": 7200, "英语": 3600, "开发": 1800, "阅读": 900, "写作": 600, "听力": 0])
        let rows = RitualWording.shareRows(summary)
        #expect(rows.map(\.name) == ["数学", "英语", "开发", "其他"])
        #expect(rows.last?.isRemainder == true && rows.last?.seconds == TimeInterval(1500))
        #expect(rows.reduce(0) { $0 + $1.seconds } == TimeInterval(14_100))
        #expect(Set(rows.map(\.id)).count == rows.count)

        // 当天只有没选分类的记录：不列构成。与有分类的记录并列时照常列出。
        summary.categories = shares(["未分类": 7200])
        #expect(RitualWording.shareRows(summary).isEmpty)
        summary.categories = shares(["数学": 7200, "未分类": 3600])
        #expect(RitualWording.shareRows(summary).map(\.name) == ["数学", "未分类"])
    }

    // MARK: - 收束今天入口

    @Test("入口只在外壳提供动作且手动收束条件成立时出现")
    func wrapUpEntryCondition() throws {
        let rig = try TestRig(now: testDate("2026-11-10T09:00:00Z"))
        var taps = 0
        func entry(_ action: (() -> Void)?) -> (() -> Void)? {
            let now = rig.controller.now
            let total = TimeMath.summary(snapshot: rig.controller.snapshot, on: now, now: now).total
            return TodayGoalPanel.wrapUpAction(action, snapshot: rig.controller.snapshot, todayTotal: total, now: now)
        }
        #expect(entry { taps += 1 } == nil, "今天没有专注")

        try rig.controller.start(title: "导数", categoryID: nil)
        rig.clock.advance(1800)
        #expect(entry { taps += 1 } == nil, "计时进行中")
        try rig.controller.end()
        #expect(rig.controller.snapshot.dailyGoal == nil)
        #expect(entry(nil) == nil, "外壳没有提供动作")
        let action = try #require(entry { taps += 1 }, "没有每日目标时也出现")
        action()
        #expect(taps == 1)

        try rig.controller.completeRitual(for: day("2026-11-10"))
        #expect(entry { taps += 1 } == nil, "今天已经收束")
    }

    // MARK: - 渲染

    @Test("仪式面板的代表状态与收束今天入口",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderRitualPanel() async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let three = shares(["数学": 3.5 * 3600, "英语": 2 * 3600, "开发": 3600], tokens: ["blue", "purple", "orange"])

        var record = sample(day: "2026-11-12", hours: 6.5)
        record.progress = 1; record.level = .goal
        record.previousTotal = hours(5) + 600; record.streakDays = 12; record.recordNote = .newRecord
        record.categories = three

        var floor = sample(day: "2026-11-12", hours: 3.5)
        floor.progress = 3.5 / 6; floor.level = .floor
        floor.previousTotal = hours(4) + 600; floor.streakDays = 3
        floor.categories = shares(["数学": 2 * 3600, "英语": 1.5 * 3600], tokens: ["blue", "purple"])

        var started = sample(day: "2026-11-12", hours: 0.75)
        started.progress = 0.75 / 6; started.level = .started
        started.categories = shares(["数学": 2700], tokens: ["blue"])

        var makeup = sample(day: "2026-11-11", hours: 4.25)
        makeup.isMakeup = true
        makeup.progress = 4.25 / 6; makeup.level = .near
        makeup.previousTotal = hours(4.25); makeup.streakDays = 2; makeup.recordNote = .rank(3)
        makeup.categories = shares(["数学": 2.25 * 3600, "未分类": 2 * 3600], tokens: ["blue", nil])

        var noGoal = sample(day: "2026-11-12", hours: 2.5)
        noGoal.progress = nil; noGoal.level = .floor
        noGoal.previousTotal = hours(1); noGoal.streakDays = 1
        noGoal.categories = shares(["阅读": 1.5 * 3600, "写作": 3600], tokens: ["green", "teal"])

        var many = record
        many.recordNote = .rank(2)
        many.categories = shares(["数学": 7200, "英语": 5400, "开发": 3600, "阅读": 2700, "写作": 1800, "听力": 1500, "口语": 900, "未分类": 300],
                                 tokens: ["blue", "purple", "orange", "green", "red", "teal", "yellow", nil])

        var long = floor
        long.categories = shares(["高等数学与线性代数综合强化训练营第二阶段": 2 * 3600, "英语四级真题精读与长难句逐句拆解练习": 1.4 * 3600,
                                  "Swift 并发与结构化任务专题": 360],
                                 tokens: ["indigo", "pink", "brown"])

        let states = [("record", record), ("floor", floor), ("started", started), ("makeup", makeup),
                      ("nogoal", noGoal), ("many", many), ("long", long)]
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            for (state, summary) in states {
                let panel = RitualPanel(summary: summary, complete: {})
                try await render(panel, scheme: scheme, to: output.appendingPathComponent("ritual-\(state)-\(name).png"))
            }
        }

        // 入口：有目标时位于“调整目标”左侧，没有目标时位于行尾。
        let rig = try TestRig(now: testDate("2026-11-10T09:00:00Z"))
        try rig.controller.start(title: "导数", categoryID: nil)
        rig.clock.advance(2 * 3600)
        try rig.controller.end()
        func card() -> some View {
            TodayGoalPanel(controller: rig.controller, editGoal: {}, openToday: {}, wrapUpToday: {})
                .padding(FocusDesign.PanelSpace.edge).frame(width: 360)
        }
        try await render(card(), scheme: .light, to: output.appendingPathComponent("wrapup-nogoal-light.png"))
        try rig.controller.saveCategory(id: nil, name: "高等数学与线性代数")
        try rig.controller.saveCategory(id: nil, name: "英语四级真题精读")
        try FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
            .saveGoal(DailyGoal(categoryIDs: rig.controller.snapshot.categories.map(\.id)))
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            try await render(card(), scheme: scheme, to: output.appendingPathComponent("wrapup-goal-\(name).png"))
        }
    }

    // MARK: - 辅助

    private func makeHost() -> RitualPanelHost {
        _ = NSApplication.shared
        return RitualPanelHost(anchor: { Self.offscreenAnchor }, isBlocked: { false }, visibleFrame: { _ in Self.offscreen })
    }

    private func containsAppKitGlass(in view: NSView) -> Bool {
        view is NSGlassEffectView || view.subviews.contains { containsAppKitGlass(in: $0) }
    }

    private func day(_ value: String) -> CalendarDay { try! CalendarDay(storageValue: value) }

    /// 断言右侧一律经此给出 TimeInterval。
    private func hours(_ value: Double) -> TimeInterval { value * 3600 }

    /// 由真实快照派生一份最小事实：当天一段未分类专注，没有目标、前一天与纪录；连续另行清空。
    /// 用例随后只改写自己关心的字段。
    private func sample(day value: String, hours amount: Double = 2) -> RitualSummary {
        let target = day(value)
        let zone = TimeZone(secondsFromGMT: 0)!
        let start = target.date(in: zone).addingTimeInterval(9 * 3600)
        let now = start.addingTimeInterval(13 * 3600)
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: zone)
        snapshot.sessions = [endedSession(start: start, end: start.addingTimeInterval(hours(amount)))]
        var summary = RitualSummary(snapshot: snapshot, history: FocusHistory(snapshot: snapshot, now: now), day: target, now: now)
        // 没有目标时尺子仍有默认保底，两小时以上会算作连续第一天。
        summary.streakDays = nil
        return summary
    }

    private func shares(_ values: KeyValuePairs<String, Double>, tokens: [String?] = []) -> [RitualSummary.CategoryShare] {
        values.enumerated().map { index, item in
            RitualSummary.CategoryShare(categoryID: item.key == "未分类" ? nil : UUID(), name: item.key,
                                        colorToken: index < tokens.count ? tokens[index] : nil, seconds: item.value)
        }
    }

    private func render<Content: View>(_ content: Content, scheme: ColorScheme, to url: URL) async throws {
        let appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        // 截图不等待进度环的出现动画。
        let hosting = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor))
            .transaction { $0.disablesAnimations = true }
            .environment(\.colorScheme, scheme).environment(\.locale, Locale(identifier: "zh_CN")))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        for _ in 0..<2 {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
            window.setContentSize(hosting.fittingSize)
        }
        hosting.layoutSubtreeIfNeeded()
        #expect(abs(hosting.bounds.width - RitualPanel.width) < 1, "内容不撑破 360 点")
        let image = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: image)
        try #require(image.representation(using: .png, properties: [:])).write(to: url)
    }
}
