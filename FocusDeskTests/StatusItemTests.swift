/**
 * [INPUT]: 依赖状态项格式、浮窗模式、标签调度与隔离计时测试设施。
 * [OUTPUT]: 验证属性颜色、逐秒刷新、模式草稿和动作提交顺序。
 * [POS]: 不启动真实应用，不访问业务库；原生窗口验收另行显式启用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import Testing
@testable import FocusDesk

@Suite("AppKit 状态项契约")
@MainActor
struct StatusItemTests {
    @Test("常色没有圆点且数字使用系统等宽字体", arguments: [ReminderPreferences.AlertStyle.dot, .coloredText])
    func normalTitle(style: ReminderPreferences.AlertStyle) throws {
        let title = StatusItemTitle.make(presentation(.normal, style: style), identity: .development)
        #expect(title.string == "Dev · 阅读 00:18:08")
        #expect(!title.string.contains("●"))
        #expect(color(title, at: 0) == .labelColor)
        let font = try #require(title.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font == NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular))
    }

    @Test("橙红文字使用语义颜色", arguments: [ReminderSeverity.attention, .critical])
    func coloredTitle(severity: ReminderSeverity) {
        let title = StatusItemTitle.make(presentation(severity), identity: .production)
        #expect(title.string == "阅读 00:18:08")
        #expect(color(title, at: 0) == (severity == .attention ? .systemOrange : .systemRed))
        #expect(color(title, at: title.length - 1) == color(title, at: 0))
        let development = StatusItemTitle.make(presentation(severity), identity: .development)
        #expect(color(development, at: 0) == .labelColor)
    }

    @Test("圆点样式只给点着色", arguments: [ReminderSeverity.attention, .critical])
    func dotTitle(severity: ReminderSeverity) {
        let title = StatusItemTitle.make(presentation(severity, style: .dot), identity: .development)
        let dot = (title.string as NSString).range(of: "●").location
        #expect(title.string == "Dev · ● 阅读 00:18:08")
        #expect(color(title, at: dot) == (severity == .attention ? .systemOrange : .systemRed))
        let dotFont = title.attribute(.font, at: dot, effectiveRange: nil) as? NSFont
        let bodyFont = title.attribute(.font, at: title.length - 1, effectiveRange: nil) as? NSFont
        #expect((dotFont?.pointSize ?? 100) < (bodyFont?.pointSize ?? 0))
        for index in 0..<title.length where index != dot { #expect(color(title, at: index) == .labelColor) }
    }

    @Test("高亮正文使用系统选中文字颜色，圆点保留等级")
    func highlight() {
        for style in [ReminderPreferences.AlertStyle.dot, .coloredText] {
            let title = StatusItemTitle.make(presentation(.critical, style: style), identity: .development, highlighted: true)
            #expect(color(title, at: title.length - 1) == .selectedMenuItemTextColor)
            if style == .dot {
                #expect(color(title, at: (title.string as NSString).range(of: "●").location) == .systemRed)
            }
        }
    }

    @Test("辅助功能包含身份，恢复名称按身份隔离")
    func identity() {
        let identities: [AppIdentity] = [.production, .development, .comparisonLatest, .comparisonCommit]
        let names = identities.map { StatusItemTitle.autosaveName(identity: $0) }
        #expect(Set(names).count == identities.count)
        for identity in identities {
            let value = presentation(.normal)
            #expect(StatusItemTitle.accessibilityLabel(value, identity: identity).hasPrefix(identity.displayName))
            let title = StatusItemTitle.make(value, identity: identity).string
            #expect(title.hasPrefix("Dev · ") == (identity != .production))
        }
        var value = presentation(.normal)
        value.accessibilityText = "FocusDesk Dev，阅读"
        #expect(StatusItemTitle.accessibilityLabel(value, identity: .development) == value.accessibilityText)
    }

    @Test("普通模式可外部关闭，提醒更新不请求焦点")
    func modes() {
        let state = StatusPanelState()
        #expect(state.mode == .hidden)
        state.open()
        #expect(state.dismissesOnOutsideClick)
        #expect(state.focusRequest == 1)
        var value = prompt()
        #expect(state.present(value))
        #expect(state.mode == .reminder)
        #expect(!state.dismissesOnOutsideClick)
        value.detail = "第 3 次提醒"
        #expect(!state.present(value))
        #expect(state.visiblePrompt?.detail == value.detail)
        #expect(state.focusRequest == 1)
        state.open()
        #expect(state.visiblePrompt == nil)
        #expect(!state.present(value))
        #expect(state.mode == .ordinary)
        #expect(state.focusRequest == 2)
    }

    @Test("旧 ID 关闭不能清除新提醒；程序关闭普通模式不关窗口")
    func dismissalIdentity() {
        let state = StatusPanelState()
        let first = prompt()
        let second = prompt()
        state.present(first)
        state.present(second)
        state.dismissReminder(first.id)
        #expect(state.visiblePrompt?.id == second.id)
        state.open()
        state.dismissReminder(second.id)
        #expect(state.mode == .ordinary)
        #expect(state.prompt == nil)
        state.present(first)
        state.dismissReminder(first.id)
        #expect(state.mode == .hidden)
    }

    @Test("开始只预填空草稿，用户清空后同一 ID 不再预填")
    func prefill() {
        let state = StatusPanelState()
        let value = prompt(actions: [.start(title: "读第二章")])
        state.present(value)
        #expect(state.prefillingStartTitle("") == "读第二章")
        state.present(value)
        #expect(state.prefillingStartTitle("") == "")
        state.present(prompt(actions: [.start(title: "新提示")]))
        #expect(state.prefillingStartTitle("我的草稿") == "我的草稿")
        state.present(prompt(actions: [.start(title: "新提示")]))
        #expect(state.prefillingStartTitle(" ") == " ")
        state.markStartTitleEdited()
        state.present(prompt(actions: [.start(title: "不可覆盖用户清空的草稿")]))
        #expect(state.prefillingStartTitle("") == "")
        state.resetStartTitleEditing()
        state.present(prompt(actions: [.start(title: "下一次开始")]))
        #expect(state.prefillingStartTitle("") == "下一次开始")
    }

    @Test("工作区替换清除编辑标记和预填标记，保留外壳模式与提醒身份")
    func replacementDrafts() {
        let state = StatusPanelState()
        let value = prompt(actions: [.start(title: "读第二章"), .snooze])
        state.present(value)
        #expect(state.prefillingStartTitle("") == "读第二章")
        state.markStartTitleEdited()
        // 同一 ID 已预填过，且用户动过草稿：替换前不再预填。
        #expect(state.prefillingStartTitle("") == "")
        let focusRequest = state.focusRequest
        state.resetWorkspaceDrafts()
        #expect(state.mode == .reminder)
        #expect(state.prompt == value)
        #expect(state.focusRequest == focusRequest)
        #expect(state.prefillingStartTitle("") == "读第二章")
    }

    @Test("原开始按钮先提交，再报告实际标题；失败保留草稿")
    func startAction() throws {
        let rig = try TestRig()
        rig.controller.draftTitle = " 阅读 "
        var actions: [ReminderAction] = []
        rig.store.failSaves = true
        #expect(!MenuSessionActions.start(rig.controller) { actions.append($0) })
        #expect(actions.isEmpty)
        #expect(rig.controller.errorMessage != nil)
        #expect(rig.controller.draftTitle == " 阅读 ")
        rig.store.failSaves = false
        let started = MenuSessionActions.start(rig.controller) { action in
            #expect(rig.store.snapshot.sessions.first?.status == .running)
            #expect(rig.store.successfulSaves == 1)
            actions.append(action)
        }
        #expect(started)
        #expect(actions == [.start(title: "阅读")])
        #expect(rig.controller.draftTitle.isEmpty)
    }

    @Test("原继续和结束按钮失败不回报，成功各提交一次并保留结束备注")
    func sessionActions() throws {
        let rig = try TestRig()
        try rig.controller.start(title: "阅读", categoryID: nil)
        rig.clock.advance(60)
        try rig.controller.pause()
        var actions: [ReminderAction] = []
        rig.store.failSaves = true
        MenuSessionActions.resume(rig.controller) { actions.append($0) }
        #expect(actions.isEmpty)
        #expect(rig.controller.currentSession?.status == .paused)
        rig.store.failSaves = false
        var saves = rig.store.successfulSaves
        MenuSessionActions.resume(rig.controller) { action in
            #expect(rig.store.snapshot.sessions.first?.status == .running)
            actions.append(action)
        }
        #expect(rig.store.successfulSaves == saves + 1)
        #expect(actions == [.resume])
        rig.clock.advance(30)
        try rig.controller.updateNote(id: #require(rig.controller.currentSession?.id), note: "从第三节继续")
        let completion = SessionCompletion()
        rig.store.failSaves = true
        MenuSessionActions.end(rig.controller, onEnd: completion.show) { actions.append($0) }
        #expect(completion.sessionID == nil)
        #expect(actions == [.resume])
        rig.store.failSaves = false
        saves = rig.store.successfulSaves
        MenuSessionActions.end(rig.controller, onEnd: completion.show) { action in
            #expect(rig.store.snapshot.sessions.first?.status == .ended)
            actions.append(action)
        }
        #expect(rig.store.successfulSaves == saves + 1)
        #expect(actions == [.resume, .end])
        #expect(completion.note == "从第三节继续")
    }

    @Test("运行和暂停始终逐秒，空闲离场降频，日界与截止时刻优先")
    func ticker() {
        let boundary = DayBoundary(timeZone: TimeZone(secondsFromGMT: 0)!, startHour: 4)
        let now = testDate("2026-11-02T03:59:40Z").addingTimeInterval(0.25)
        #expect(MenuBarTicker.nextRefreshDate(now: now, status: .running, boundary: boundary)
                == testDate("2026-11-02T03:59:41Z"))
        let dayEnd = testDate("2026-11-02T04:00:00Z")
        #expect(MenuBarTicker.nextRefreshDate(now: now, status: .paused, boundary: boundary)
                == testDate("2026-11-02T03:59:41Z"))
        #expect(MenuBarTicker.nextRefreshDate(now: now, status: nil, boundary: boundary) == dayEnd)
        let cutoff = now.addingTimeInterval(5)
        #expect(MenuBarTicker.nextRefreshDate(now: now, status: nil, boundary: boundary, additionalDeadline: cutoff) == cutoff)
        #expect(MenuBarTicker.nextRefreshDate(now: dayEnd, status: nil, boundary: boundary, additionalDeadline: cutoff)
                == dayEnd.addingTimeInterval(60))
        for status in [SessionStatus.paused, nil] {
            #expect(MenuBarTicker.nextRefreshDate(now: dayEnd, status: status, boundary: boundary, presence: .away)
                    == dayEnd.addingTimeInterval(status == .paused ? 1 : 300))
            #expect(MenuBarTicker.nextRefreshDate(now: now, status: status, boundary: boundary,
                                                 additionalDeadline: cutoff, presence: .away)
                    == (status == .paused ? testDate("2026-11-02T03:59:41Z") : cutoff))
        }
        let fractionalDeadline = now.addingTimeInterval(0.2)
        #expect(MenuBarTicker.nextRefreshDate(now: now, status: .paused, boundary: boundary,
                                             additionalDeadline: fractionalDeadline) == fractionalDeadline)
        #expect(MenuBarTicker.nextRefreshDate(now: now, status: .running, boundary: boundary, presence: .away)
                == testDate("2026-11-02T03:59:41Z"))
    }

    @Test("浮窗尺寸变化固定顶边，多屏边缘不越界")
    func anchor() {
        let visible = NSRect(x: -1280, y: 0, width: 1280, height: 770)
        let anchor = NSRect(x: -40, y: 770, width: 30, height: 24)
        let short = StatusItemController.anchoredFrame(contentSize: NSSize(width: 360, height: 300), anchor: anchor, visibleFrame: visible)
        let tall = StatusItemController.anchoredFrame(contentSize: NSSize(width: 360, height: 650), anchor: anchor, visibleFrame: visible)
        #expect(visible.contains(short))
        #expect(visible.contains(tall))
        #expect(short.maxY == tall.maxY)
        #expect(short.maxX == visible.maxX)
    }

    @Test("状态项位置只在菜单栏内可信；否则由日常浮窗的位置反推，浮窗不贴菜单栏时放弃")
    func trustedStatusItemAnchor() {
        // 1728×1117 的屏幕，菜单栏高 33 点。
        let screens = [(frame: NSRect(x: 0, y: 0, width: 1728, height: 1117),
                        visibleFrame: NSRect(x: 0, y: 0, width: 1728, height: 1084))]
        #expect(StatusItemController.liesInMenuBar(NSRect(x: 1300, y: 1088, width: 90, height: 24), screens: screens))
        // 实测：系统托管状态项时，本进程的按钮窗口落在屏幕左侧中部。
        #expect(!StatusItemController.liesInMenuBar(NSRect(x: 0, y: 436, width: 64, height: 64), screens: screens))
        #expect(!StatusItemController.liesInMenuBar(.zero, screens: screens))
        #expect(!StatusItemController.liesInMenuBar(NSRect(x: -3000, y: 1088, width: 90, height: 24), screens: screens))

        let panel = NSRect(x: 1134, y: 682, width: 360, height: 400)
        let anchor = StatusItemController.anchor(abovePanel: panel, screens: screens)
        #expect(anchor == NSRect(x: 1314, y: 1086, width: 0, height: 0))
        // 由反推的锚点定位的面板，与日常浮窗同一水平位置、同一上缘。
        let ritual = StatusItemController.anchoredFrame(contentSize: NSSize(width: 360, height: 244), anchor: anchor!,
                                                        visibleFrame: screens[0].visibleFrame)
        #expect(ritual.minX == panel.minX && ritual.maxY == panel.maxY)
        #expect(StatusItemController.anchor(abovePanel: NSRect(x: 400, y: 300, width: 360, height: 400), screens: screens) == nil)
        #expect(StatusItemController.anchor(abovePanel: .zero, screens: screens) == nil)
    }

    private func presentation(_ severity: ReminderSeverity, style: ReminderPreferences.AlertStyle = .coloredText) -> MenuBarPresentation {
        MenuBarPresentation(text: "阅读 00:18:08", severity: severity, style: style, accessibilityText: "阅读，累计 18 分 8 秒")
    }

    private func color(_ value: NSAttributedString, at index: Int) -> NSColor? {
        value.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
    }

    private func prompt(actions: [ReminderAction] = [.resume, .end]) -> ReminderPrompt {
        ReminderPrompt(id: UUID(), kind: .pause, level: .panel, title: "阅读已暂停 23 分钟", detail: "12:07 起", actions: actions)
    }
}
