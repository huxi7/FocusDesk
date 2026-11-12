/**
 * [INPUT]: 依赖 AppKit、ScreenCaptureKit、MenuPanel 和独立内存控制器。
 * [OUTPUT]: 验证系统菜单栏归属、提醒玻璃、标题幂等与输入。
 * [POS]: 归属测试使用独立系统状态项；合成验收只捕获测试窗口。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import ScreenCaptureKit
import Testing
@testable import FocusDesk

@Suite("状态项原生窗口", .serialized)
@MainActor
struct StatusItemNativeTests {
    @Test("提醒外壳不创建或改写系统菜单栏状态项",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_STATUS_GUI_TESTS"] == "1"))
    func nativeMenuOwnership() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try #require(item.button)
        button.title = "Native test"
        let status = StatusItemController(identity: .development, usesNativeMenuBar: true)
        defer { status.stop() }
        #expect(status.statusItem == nil)
        let presentation = MenuBarPresentation(text: "阅读 00:18:08", severity: .attention,
            style: .dot, accessibilityText: "阅读，累计 18 分 8 秒")
        status.render(presentation)
        #expect(status.state.menuBarPresentation == presentation)
        #expect(button.title == "Native test")
        status.stop()
        #expect(item.isVisible)
        #expect(button.window != nil)
    }

    @Test("原生浮窗的透明圆角与固定页脚边界",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_PANEL_RENDER_DIR"] != nil))
    func renderPanelChrome() async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_PANEL_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let rig = try TestRig()
        try rig.controller.start(title: "高数错题复盘", categoryID: nil)
        rig.clock.advance(3207)
        try rig.controller.pause()
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now })
        try plan.saveGoal(DailyGoal())
        let today = DayBoundary(rig.controller.snapshot).day(containing: rig.controller.now)
        for (title, days) in [("高数阶段测验", 12), ("英语四级 · 第二轮真题", 32)] {
            try plan.saveCountdown(CountdownRecord(title: title, startDay: today, targetDay: today.adding(days: days)))
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let previousAppearance = NSApp.appearance
            NSApp.appearance = NSAppearance(named: appearance)
            defer { NSApp.appearance = previousAppearance }
            let panel = StatusPanel()
            #expect(panel.hasShadow)
            let host = StatusPanelContainer(content: AnyView(MenuPanel(controller: rig.controller, navigation: WorkbenchNavigation())
                .environment(\.colorScheme, name == "light" ? .light : .dark)))
            panel.appearance = NSAppearance(named: appearance)
            panel.contentViewController = host
            defer { panel.contentViewController = nil; panel.close() }
            let size = host.hosting.sizeThatFits(in: NSSize(width: 360, height: 750))
            panel.setContentSize(StatusPanelContainer.windowSize(for: size))
            panel.allowsInput = true
            panel.makeKeyAndOrderFront(nil)
            host.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            host.view.layoutSubtreeIfNeeded()
            let glass = host.glass
            #expect(glass.style == .regular)
            #expect(glass.cornerRadius == FocusDesign.PanelSpace.cornerRadius)
            #expect(glass.layer?.masksToBounds != true)
            #expect(glass.frame == host.view.bounds.insetBy(dx: StatusPanelContainer.drawingInset,
                                                          dy: StatusPanelContainer.drawingInset))
            #expect(host.hosting.view.frame.size == glass.bounds.size)
            #expect(host.view.hitTest(NSPoint(x: 2, y: 2)) == nil)
            let capture = try #require(panel.contentView?.superview)
            let image = try #require(capture.bitmapImageRepForCachingDisplay(in: capture.bounds))
            capture.cacheDisplay(in: capture.bounds, to: image)
            for point in [(0, 0), (image.pixelsWide - 1, 0), (0, image.pixelsHigh - 1), (image.pixelsWide - 1, image.pixelsHigh - 1)] {
                let color = try #require(image.colorAt(x: point.0, y: point.1))
                #expect(color.alphaComponent < 0.05, "圆角外必须透明，不能留下实色矩形")
            }
            try #require(image.representation(using: .png, properties: [:])).write(to: output.appendingPathComponent("status-panel-\(name).png"))
            func scrollViews(in view: NSView) -> [NSScrollView] {
                ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
            }
            let scroll = try #require(scrollViews(in: host.view).first)
            #expect(scroll.borderType == .noBorder)
            #expect(!scroll.drawsBackground)
            print("Panel \(name): visible \(size), window \(panel.frame.size), glass drawing inset 16pt")
            if ProcessInfo.processInfo.environment["FOCUSDESK_PANEL_COMPOSITE"] == "1" {
                try await captureComposite(panel, name: name, output: output)
                if name == "dark" {
                    // 复用同一宿主缩短，再拉长；检查上一尺寸的正文或页脚不留在玻璃后。
                    try rig.controller.end()
                    try await Task.sleep(for: .milliseconds(100))
                    let idleSize = host.hosting.sizeThatFits(in: NSSize(width: 360, height: 750))
                    panel.setContentSize(StatusPanelContainer.windowSize(for: idleSize))
                    host.view.layoutSubtreeIfNeeded()
                    panel.invalidateShadow()
                    try await captureComposite(panel, name: "dark-idle-resized", output: output)
                    try rig.controller.start(title: "长事项名称检查 · 在同一浮窗中开始新的计时任务并检查底部残影", categoryID: nil)
                    try await Task.sleep(for: .milliseconds(100))
                    let runningSize = host.hosting.sizeThatFits(in: NSSize(width: 360, height: 750))
                    panel.setContentSize(StatusPanelContainer.windowSize(for: runningSize))
                    host.view.layoutSubtreeIfNeeded()
                    panel.invalidateShadow()
                    try await captureComposite(panel, name: "dark-running-resized", output: output)
                }
            }
        }
    }

    private func captureComposite(_ panel: NSPanel, name: String, output: URL) async throws {
        let screen = try #require(NSScreen.main)
        panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - panel.frame.width / 2,
                                     y: screen.visibleFrame.midY - panel.frame.height / 2))
        let backdrop = NSWindow(contentRect: panel.frame.insetBy(dx: -48, dy: -48),
                                styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.backgroundColor = .windowBackgroundColor
        backdrop.contentView = NSHostingView(rootView: HStack(spacing: 0) {
            Color(red: 0.89, green: 0.66, blue: 0.46)
            Color(red: 0.56, green: 0.79, blue: 0.76)
        }.frame(width: backdrop.frame.width, height: backdrop.frame.height))
        defer { backdrop.close() }
        backdrop.orderFrontRegardless()
        panel.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(250))
        let share = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let window = try #require(share.windows.first { $0.windowID == CGWindowID(panel.windowNumber) })
        let background = try #require(share.windows.first { $0.windowID == CGWindowID(backdrop.windowNumber) })
        let displayID = try #require(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID)
        let display = try #require(share.displays.first { $0.displayID == displayID })
        let filter = SCContentFilter(display: display, including: [background, window])
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = false
        config.ignoreShadowsDisplay = false
        // 两个测试窗口的完整合成，包含玻璃以外 40 点区域。其他应用不在过滤器中。
        let bounds = window.frame.insetBy(dx: -24, dy: -24)
        config.sourceRect = bounds.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(bounds.width * screen.backingScaleFactor)
        config.height = Int(bounds.height * screen.backingScaleFactor)
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let bitmap = NSBitmapImageRep(cgImage: image)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: output.appendingPathComponent("status-panel-\(name)-composite.png"))
        print("Composite \(name): two test windows, glass plus 40pt exterior, shadows included")
    }

    @Test("快照外观通知与重复呈现不重复写入标题",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_STATUS_GUI_TESTS"] == "1"
                   && ProcessInfo.processInfo.environment["FOCUSDESK_STATUS_TEST_DIRECTORY"] != nil))
    func idempotentTitle() throws {
        let directory = try #require(ProcessInfo.processInfo.environment["FOCUSDESK_STATUS_TEST_DIRECTORY"])
        let isolatedURL = URL(fileURLWithPath: directory).resolvingSymlinksInPath()
        let temporaryURL = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        #expect(isolatedURL.path.hasPrefix(temporaryURL.path + "/"))
        guard isolatedURL.path.hasPrefix(temporaryURL.path + "/") else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let status = StatusItemController(identity: .development)
        defer { status.stop() }
        let button = try #require(status.statusItem?.button)
        var titleWrites = 0
        var alternateWrites = 0
        let titleObserver = button.observe(\.attributedTitle, options: [.new]) { _, _ in
            MainActor.assumeIsolated { titleWrites += 1 }
        }
        let alternateObserver = button.observe(\.attributedAlternateTitle, options: [.new]) { _, _ in
            MainActor.assumeIsolated { alternateWrites += 1 }
        }
        defer {
            titleObserver.invalidate()
            alternateObserver.invalidate()
        }
        var presentation = MenuBarPresentation(text: "阅读 00:18:08", severity: .normal, style: .dot,
                                               accessibilityText: "阅读，累计 18 分 8 秒")
        status.render(presentation)
        #expect(titleWrites == 1)
        #expect(alternateWrites == 1)
        for _ in 0..<10 {
            status.render(presentation)
            // 复现快照绘制产生的同值 KVO；不改系统外观偏好。
            button.willChangeValue(forKey: "effectiveAppearance")
            button.didChangeValue(forKey: "effectiveAppearance")
        }
        for name in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastDarkAqua] {
            button.appearance = NSAppearance(named: name)
        }
        #expect(titleWrites == 1)
        #expect(alternateWrites == 1)
        presentation.severity = .attention
        status.render(presentation)
        #expect(titleWrites == 2)
        #expect(alternateWrites == 2)
        status.state.open()
        status.render(presentation)
        #expect(titleWrites == 3)
        #expect(alternateWrites == 2)
        #expect(button.isHighlighted)
        let title = button.attributedTitle
        #expect(title.attribute(.foregroundColor, at: title.length - 1, effectiveRange: nil) as? NSColor
                == .selectedMenuItemTextColor)
        let dot = (title.string as NSString).range(of: "●").location
        #expect(title.attribute(.foregroundColor, at: dot, effectiveRange: nil) as? NSColor == .systemOrange)
        status.state.hide()
        status.render(presentation)
        #expect(titleWrites == 4)
        #expect(alternateWrites == 2)
        #expect(!button.isHighlighted)
        button.needsDisplay = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                    object: nil)
        // AppKit 可立即完成绘制；验证通知没有重新写入标题，不依赖瞬时脏标记。
        #expect(titleWrites == 4)
        #expect(alternateWrites == 2)
    }

    @Test("同一宿主支持普通输入与非激活提醒",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_STATUS_GUI_TESTS"] == "1"
                   && ProcessInfo.processInfo.environment["FOCUSDESK_STATUS_TEST_DIRECTORY"] != nil))
    func panelLifecycle() async throws {
        let directory = try #require(ProcessInfo.processInfo.environment["FOCUSDESK_STATUS_TEST_DIRECTORY"])
        let isolatedURL = URL(fileURLWithPath: directory).resolvingSymlinksInPath()
        let temporaryURL = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        #expect(isolatedURL.path.hasPrefix(temporaryURL.path + "/"))
        guard isolatedURL.path.hasPrefix(temporaryURL.path + "/") else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let rig = try TestRig()
        let status = StatusItemController(identity: .development)
        defer { status.stop() }
        let completion = SessionCompletion()
        let navigation = WorkbenchNavigation()
        var actions: [ReminderAction] = []
        status.onReminderAction = { _, action in actions.append(action) }
        status.setContent(MenuPanel(controller: rig.controller, navigation: navigation, completion: completion,
                                    statusState: status.state,
                                    onReminderAction: { [weak status] in status?.reportReminderAction($0) },
                                    openWorkbenchAction: {}, closePanelAction: { [weak status] in status?.closePanel() }))
        status.render(MenuBarPresentation(text: "FocusDesk", severity: .normal, style: .dot, accessibilityText: "未开始专注"))
        let initialKeyWindow = app.keyWindow
        let initiallyActive = app.isActive
        var prompt = ReminderPrompt(id: UUID(), kind: .start, level: .panel, title: "尚未开始专注",
                                    detail: "已在场 30 分钟", actions: [.start(title: "阅读"), .snooze, .writeNextFirstTask])
        status.presentReminder(prompt)
        try await Task.sleep(for: .milliseconds(150))
        #expect(status.panel.isVisible)
        #expect(!status.panel.isKeyWindow)
        #expect(app.keyWindow === initialKeyWindow)
        #expect(app.isActive == initiallyActive)
        #expect(rig.controller.draftTitle == "阅读")
        for type in [NSEvent.EventType.leftMouseDown, .rightMouseDown, .otherMouseDown] {
            let click = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 2, y: 2),
                modifierFlags: [], timestamp: 0, windowNumber: status.panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            status.panel.sendEvent(click)
            #expect(status.panel.isVisible)
            #expect(!status.panel.isKeyWindow)
        }
        let firstFrame = status.panel.frame
        prompt.detail = String(repeating: "今日尚未开始专注。", count: 25)
        status.presentReminder(prompt)
        try await Task.sleep(for: .milliseconds(150))
        #expect(!status.panel.isKeyWindow)
        #expect(status.panel.frame.height > firstFrame.height)
        #expect(abs(status.panel.frame.maxY - firstFrame.maxY) < 1)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: app)
        #expect(status.panel.isVisible)

        status.reportReminderAction(.writeNextFirstTask)
        try await Task.sleep(for: .milliseconds(150))
        #expect(status.panel.isKeyWindow)
        #expect(status.state.isEditingNextFirstTask)
        status.state.nextFirstTaskTitle = "检查第二章"
        let snapshot = rig.store.snapshot
        status.reportReminderAction(.saveNextFirstTask(title: "检查第二章"))
        #expect(actions == [.writeNextFirstTask, .saveNextFirstTask(title: "检查第二章")])
        #expect(status.panel.isVisible)
        #expect(rig.store.snapshot == snapshot)
        status.openPanel()
        try await Task.sleep(for: .milliseconds(100))
        #expect(status.panel.isKeyWindow)
        #expect(status.panel.firstResponder != nil)
        #expect(status.state.nextFirstTaskTitle == "检查第二章")
        #expect(rig.controller.draftTitle == "阅读")
        let canvasClick = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 2, y: 2),
            modifierFlags: [], timestamp: 0, windowNumber: status.panel.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        status.panel.sendEvent(canvasClick)
        #expect(!status.panel.isVisible)
        status.openPanel()
        let reportedActions = actions
        status.beginNextFirstTask(prompt)
        try await Task.sleep(for: .milliseconds(100))
        #expect(status.panel.isKeyWindow)
        #expect(status.state.visiblePrompt?.id == prompt.id)
        #expect(status.state.isEditingNextFirstTask)
        #expect(status.state.nextFirstTaskTitle == "检查第二章")
        #expect(actions == reportedActions)
        status.openPanel()
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: app)
        #expect(!status.panel.isVisible)
        status.presentReminder(prompt)
        status.panel.sendEvent(try keyEvent("\u{1b}", keyCode: 53, in: status.panel))
        #expect(!status.panel.isVisible)
        #expect(actions.last == .dismiss)

        status.openPanel()
        try await Task.sleep(for: .milliseconds(100))
        let editor = try #require(status.panel.firstResponder as? NSTextView)
        editor.insertText("验证输入", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(rig.controller.draftTitle.contains("验证输入"))
        #expect(MenuSessionActions.start(rig.controller) { status.reportReminderAction($0) })
        try await Task.sleep(for: .milliseconds(100))
        let shortcut = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                                                    modifierFlags: [.command, .shift], timestamp: 0,
                                                    windowNumber: status.panel.windowNumber, context: nil,
                                                    characters: "P", charactersIgnoringModifiers: "p",
                                                    isARepeat: false, keyCode: 35))
        #expect(status.panel.performKeyEquivalent(with: shortcut))
        #expect(rig.controller.currentSession?.status == .paused)
        try await Task.sleep(for: .milliseconds(100))
        #expect(status.panel.performKeyEquivalent(with: shortcut))
        #expect(rig.controller.currentSession?.status == .running)

        try rig.controller.pause()
        completion.show(endedSession(start: rig.clock.read().wall.addingTimeInterval(-60), end: rig.clock.read().wall))
        completion.beginEditing()
        completion.note = "旧备注草稿"
        status.state.nextFirstTaskTitle = "旧明日草稿"
        try rig.controller.replace(with: rig.controller.snapshot)
        try await Task.sleep(for: .milliseconds(100))
        #expect(completion.sessionID == nil)
        #expect(completion.note.isEmpty)
        #expect(status.state.nextFirstTaskTitle.isEmpty)
        #expect(status.state.mode == .ordinary)
        #expect(status.panel.isVisible)

        let otherWindow = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 100, height: 100),
                                  styleMask: [.titled], backing: .buffered, defer: true)
        otherWindow.isReleasedWhenClosed = false
        defer { otherWindow.orderOut(nil) }
        otherWindow.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!status.panel.isVisible)
    }

    private func keyEvent(_ characters: String, keyCode: UInt16, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil,
                                     characters: characters, charactersIgnoringModifiers: characters,
                                     isARepeat: false, keyCode: keyCode))
    }

}

