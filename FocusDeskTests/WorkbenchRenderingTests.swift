/**
 * [INPUT]: 依赖真实 SwiftUI 视图、AppKit 离屏渲染和隔离测试快照。
 * [OUTPUT]: 检查工作台、设置分区与分段控件。截图覆盖两种配速样式的自动和手动。
 *           设置验收默认运行：分区切换、窄窗工具栏、失败行内反馈不重建控件、关闭提醒保留参数占位。
 * [POS]: 隔离快照覆盖窄窗、开发预览、长字段与固定详情操作区与收敛后的计划动作；动画需实机验证。
 *        截图用例需要 FOCUSDESK_RENDER_DIR；设置验收只读取原生控件的身份、状态与位置，不比较像素。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("原生布局快照", .serialized)
@MainActor
struct WorkbenchRenderingTests {
    @Test("设置四个分区的浅深色窄窗布局", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderSettingsSections() async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let now = testDate("2026-11-02T07:25:00Z")
        let controller = try SessionController(store: MemorySessionStore(snapshot: sample(now: now)), clock: TestClock(now: now))
        let backup = try BackupService(directory: output.appendingPathComponent("Backups"))
        let names: [SettingsSection: String] = [.display: "display", .reminders: "reminders", .time: "time", .data: "data"]
        for scheme in [ColorScheme.light, .dark] {
            for section in SettingsSection.allCases {
                let page = SettingsView(controller: controller, backup: backup, navigation: WorkbenchNavigation(), section: section)
                let name = "settings-\(try #require(names[section]))-\(scheme == .light ? "light" : "dark").png"
                try await render(page, size: NSSize(width: 560, height: 620), scheme: scheme, at: output.appendingPathComponent(name))
            }
        }
        // 关闭的提醒保留参数占位；保存失败只在所属行标红。
        let store = MemorySessionStore(snapshot: sample(now: now))
        let form = SettingsForm(controller: try SessionController(store: store, clock: TestClock(now: now)))
        form.preference(\.pauseReminderEnabled, field: .pauseReminder).wrappedValue = false
        store.failSaves = true
        form.preference(\.wrapUpLeadMinutes, field: .wrapUp).wrappedValue = 45
        try await render(ReminderSettings(form: form).groupBoxStyle(FocusGroupBoxStyle()),
                         size: NSSize(width: 460, height: 420), scheme: .light,
                         at: output.appendingPathComponent("settings-reminders-disabled-error.png"))
    }

    // MARK: - 设置验收（默认运行）

    @Test("设置工具栏提供四个分区；窄窗不溢出不重叠；收工时间跳到计划页")
    func settingsSectionsSwitchInNarrowWindow() async throws {
        _ = NSApplication.shared
        let rig = try TestRig()
        let navigation = WorkbenchNavigation()
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let workbench = WorkbenchView(controller: rig.controller,
                                      plan: FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now }),
                                      backup: try BackupService(directory: directory), navigation: navigation)
        let (window, root) = host(workbench, size: NSSize(width: 780, height: 600), windowChrome: true)
        defer { window.contentViewController = nil; window.close() }
        try await settle(root)
        navigation.showSettings()
        try await settle(root)

        let control = try narrowToolbarSegments(in: window, identifier: "settings.section")
        #expect((0..<control.segmentCount).map { control.label(forSegment: $0) } == ["显示", "提醒", "时间", "数据"])

        // 各分区的原生控件组成互不相同；回到首个分区后恢复原组成。
        func signature() -> [Int] {
            [nativeViews(NSSwitch.self, in: root).count, nativeViews(NSStepper.self, in: root).count,
             nativeViews(NSButton.self, in: root).count]
        }
        var signatures: [[Int]] = []
        for index in [0, 1, 2, 3, 0] {
            control.selectedSegment = index
            control.sendAction(control.action, to: control.target)
            try await settle(root)
            signatures.append(signature())
        }
        #expect(Set(signatures.prefix(4)).count == 4, "四个分区各有独立内容：\(signatures)")
        #expect(signatures[4] == signatures[0])

        // 提醒分区只有一个动作按钮：前往计划页修改收工时间，不在设置页原地编辑目标。
        control.selectedSegment = 1
        control.sendAction(control.action, to: control.target)
        try await settle(root)
        let actions = nativeViews(NSButton.self, in: root)
        try #require(actions.count == 1)
        actions[0].performClick(nil)
        #expect(navigation.page == .plan)
        #expect(navigation.planEditor?.id == "daily-goal")
        navigation.planEditor = nil
    }

    @Test("预览分段在最窄窗口内切换；示例设置跨分区保留")
    func previewSectionsSwitchInNarrowWindow() async throws {
        _ = NSApplication.shared
        let rig = try TestRig()
        let original = rig.controller.snapshot
        let navigation = WorkbenchNavigation(identity: .development)
        navigation.showPreview()
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let workbench = WorkbenchView(controller: rig.controller,
                                      plan: FocusPlanController(workspace: rig.controller.workspace, now: { rig.controller.now }),
                                      backup: try BackupService(directory: directory), navigation: navigation)
        let (window, root) = host(workbench, size: NSSize(width: 780, height: 600), windowChrome: true)
        defer { window.contentViewController = nil; window.close() }
        try await settle(root)

        let control = try narrowToolbarSegments(in: window, identifier: "preview.section")
        #expect((0..<control.segmentCount).map { control.label(forSegment: $0) } == ["概览", "计划", "记录", "设置", "提醒", "反馈"])
        #expect(control.selectedSegment == 0)
        #expect(nativeViews(NSSwitch.self, in: root).isEmpty)

        control.selectedSegment = 3
        control.sendAction(control.action, to: control.target)
        try await settle(root)
        let title = try #require(rows(NSSwitch.self, in: root).first)
        let before = title.state
        title.performClick(nil)
        try await settle(root)
        let changed = title.state
        #expect(changed != before)

        for index in [4, 5, 1, 2, 0, 3] {
            control.selectedSegment = index
            control.sendAction(control.action, to: control.target)
            try await settle(root)
            #expect(navigation.page == .preview)
            if index == 4 { #expect(nativeViews(NSSwitch.self, in: root).isEmpty) }
        }
        #expect(rows(NSSwitch.self, in: root).first?.state == changed)
        #expect(rig.controller.snapshot == original)
        navigation.showSettings()
        try await settle(root)
        #expect(window.toolbar?.items.contains { $0.itemIdentifier.rawValue == "preview.section" } == false)
        _ = try narrowToolbarSegments(in: window, identifier: "settings.section")
    }

    @Test("保存失败只在所属行显示错误，控件不重建；重试成功后错误消失")
    func failedSaveMarksRowWithoutRebuilding() async throws {
        _ = NSApplication.shared
        let rig = try TestRig()
        let form = SettingsForm(controller: rig.controller)
        let (window, root) = host(ReminderSettings(form: form).groupBoxStyle(FocusGroupBoxStyle()),
                                  size: NSSize(width: 560, height: 600))
        defer { window.contentViewController = nil; window.close() }
        try await settle(root)
        let switches = rows(NSSwitch.self, in: root)
        let steppers = rows(NSStepper.self, in: root)
        try #require(switches.count == 3 && steppers.count == 3)
        let document = try #require(nativeScrollViews(in: root).first?.documentView)
        let height = document.frame.height
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        switches[0].performClick(nil)
        try await settle(root)
        #expect(form.failure(.startReminder) != nil && form.failures.count == 1, "只有开工提醒一行标红")
        #expect(document.frame.height > height, "错误文案占据所属行下方的可见位置")
        #expect(rows(NSSwitch.self, in: root).elementsEqual(switches, by: ===), "失败不重建开关")
        #expect(rows(NSStepper.self, in: root).elementsEqual(steppers, by: ===), "失败不重建数值控件")
        #expect(switches.allSatisfy { $0.state == .on }, "开关回读已保存的值")
        #expect(rig.controller.snapshot == before && rig.store.snapshot == before)
        let failedHeight = document.frame.height
        switches[0].performClick(nil)
        try await settle(root)
        #expect(switches[0].state == .on, "连续失败同样回读")
        #expect(abs(document.frame.height - failedHeight) < 0.5, "同一行只显示一条错误")
        rig.store.failSaves = false
        switches[0].performClick(nil)
        try await settle(root)
        #expect(form.failures.isEmpty)
        #expect(switches[0].state == .off)
        #expect(abs(document.frame.height - height) < 0.5, "错误行随成功保存消失")
        #expect(!rig.controller.snapshot.reminderPreferences.startReminderEnabled)
    }

    @Test("关闭提醒后分钟数保留原位与原值，只禁用并变淡")
    func disabledReminderKeepsParameterInPlace() async throws {
        _ = NSApplication.shared
        let rig = try TestRig()
        let form = SettingsForm(controller: rig.controller)
        let (window, root) = host(ReminderSettings(form: form).groupBoxStyle(FocusGroupBoxStyle()),
                                  size: NSSize(width: 560, height: 600))
        defer { window.contentViewController = nil; window.close() }
        try await settle(root)
        let switches = rows(NSSwitch.self, in: root)
        let steppers = rows(NSStepper.self, in: root)
        let fields = rows(NSTextField.self, in: root)
        try #require(switches.count == 3 && steppers.count == 3 && fields.count == 3)
        func frames() -> [NSRect] { (switches + steppers + fields).map { $0.convert($0.bounds, to: root) } }
        func opacity(_ view: NSView) -> CGFloat { sequence(first: view, next: \.superview).map(\.alphaValue).min() ?? 1 }
        let placed = frames()
        let minutes = rig.controller.snapshot.reminderPreferences.pauseReminderMinutes
        switches[1].performClick(nil)
        try await settle(root)
        #expect(!rig.controller.snapshot.reminderPreferences.pauseReminderEnabled)
        #expect(rows(NSStepper.self, in: root).elementsEqual(steppers, by: ===), "参数控件仍在")
        #expect(rows(NSTextField.self, in: root).elementsEqual(fields, by: ===))
        #expect(frames() == placed, "关闭开关不移动任何控件")
        #expect(!steppers[1].isEnabled && !fields[1].isEnabled)
        #expect(opacity(steppers[1]) < 1 && opacity(fields[1]) < 1, "停用的参数变淡")
        #expect(fields[1].stringValue == String(minutes), "分钟数保留原值")
        #expect(rig.controller.snapshot.reminderPreferences.pauseReminderMinutes == minutes)
        for index in [0, 2] {
            #expect(steppers[index].isEnabled && opacity(steppers[index]) == 1, "其他行不受影响")
        }

        switches[1].performClick(nil)
        try await settle(root)
        #expect(steppers[1].isEnabled && fields[1].isEnabled && opacity(steppers[1]) == 1)
        #expect(frames() == placed)
    }

    @Test("两种配速设置、停用目标与到达摘要", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderReminderSettings() async throws {
        let directory = try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"])
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let now = testDate("2026-11-02T07:25:00Z")
        var snapshot = sample(now: now)
        snapshot.dailyGoal?.floorSeconds = 2700
        snapshot.dailyGoal?.endOfDayMinutes = 1355
        snapshot.dailyGoal?.isEnabled = false
        snapshot.arrivals = [ArrivalRecord(day: DayBoundary(snapshot).day(containing: now), arrivedAt: now.addingTimeInterval(-7200))]
        let controller = try SessionController(store: MemorySessionStore(snapshot: snapshot), clock: TestClock(now: now))
        let plan = FocusPlanController(workspace: controller.workspace, now: { now })
        for manual in [false, true] {
            var preferences = controller.snapshot.reminderPreferences
            preferences.paceMode = manual ? .manual : .automatic
            try controller.savePreferences(preferences)
            let content = DisplaySettings(form: SettingsForm(controller: controller), loginItem: .shared,
                                          showsPaceDetails: true).groupBoxStyle(FocusGroupBoxStyle())
            let mode = manual ? "manual" : "automatic"
            let size = NSSize(width: 460, height: 640)
            try await render(content, size: size, scheme: .light,
                             at: output.appendingPathComponent("pace-\(mode).png"))
            let original = SettingsPage {
                MenuBarSettings(form: SettingsForm(controller: controller), showsPaceDetails: true, paceLayout: .original)
            }.groupBoxStyle(FocusGroupBoxStyle())
            try await render(original, size: size, scheme: .light,
                             at: output.appendingPathComponent("pace-original-\(mode).png"))
        }
        try await render(DailyGoalEditor(controller: controller, plan: plan),
                         size: NSSize(width: FocusDesign.editorWidth, height: 540), scheme: .light,
                         at: output.appendingPathComponent("goal-disabled-v4.png"), contentSized: true)
        let timeline = ReviewDayTimeline(snapshot: snapshot, date: now, filter: .all, now: now,
                                        selectedSessionID: nil, isRecovering: false,
                                        select: { _ in }, edit: { _ in }, delete: { _ in })
        try await render(timeline, size: NSSize(width: 280, height: 400), scheme: .light,
                         at: output.appendingPathComponent("arrival-v4.png"))
    }

    @Test("渲染工作台的代表状态", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderWorkbench() async throws {
        guard let directory = ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] else { return }
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let now = testDate("2026-11-02T07:25:00Z")
        let clock = TestClock(now: now)
        let snapshot = sample(now: now)
        let store = MemorySessionStore(snapshot: snapshot)
        let controller = try SessionController(store: store, clock: clock)
        let navigation = WorkbenchNavigation()
        navigation.selectedDate = now
        let plan = FocusPlanController(workspace: controller.workspace, now: { controller.now })
        let backup = try BackupService(directory: output.appendingPathComponent("Backups"))
        try await backup.backup(snapshot, now: now)
        func workbench(_ value: SessionController) -> WorkbenchView {
            WorkbenchView(controller: value,
                          plan: FocusPlanController(workspace: value.workspace, now: { value.now }),
                          backup: backup, navigation: navigation)
        }
        for scheme in [ColorScheme.light, .dark] {
            let name = scheme == .light ? "light" : "dark"
            try await render(MenuPanel(controller: controller, navigation: navigation), size: NSSize(width: 360, height: 570), scheme: scheme, at: output.appendingPathComponent("panel-paused-\(name).png"))
            try await render(workbench(controller), size: NSSize(width: 980, height: 650), scheme: scheme, at: output.appendingPathComponent("review-\(name).png"), windowChrome: true)
        }
        try await render(workbench(controller),
                         size: NSSize(width: 1280, height: 1250), scheme: .light,
                         at: output.appendingPathComponent("review-expanded.png"), windowChrome: true)
        try await render(workbench(controller),
                         size: NSSize(width: 780, height: 1700), scheme: .light,
                         at: output.appendingPathComponent("review-narrow.png"), windowChrome: true)
        try await render(workbench(controller),
                         size: NSSize(width: 980, height: 1400), scheme: .dark,
                         at: output.appendingPathComponent("review-this-week.png"), windowChrome: true,
                         transition: { navigation.period = .thisWeek })
        try await render(workbench(controller),
                         size: NSSize(width: 980, height: 1400), scheme: .light,
                         at: output.appendingPathComponent("review-last-week.png"), windowChrome: true,
                         transition: { navigation.period = .lastWeek })
        navigation.period = .recent
        let emptyController = try SessionController(store: MemorySessionStore(snapshot: .empty(now: now, timeZone: TimeZone(identifier: "Asia/Shanghai")!)), clock: clock)
        try await render(workbench(emptyController),
                         size: NSSize(width: 980, height: 1400), scheme: .light,
                         at: output.appendingPathComponent("review-empty.png"), windowChrome: true)
        try await render(DailyGoalEditor(controller: controller, plan: plan), size: NSSize(width: FocusDesign.editorWidth, height: 470), scheme: .light, at: output.appendingPathComponent("goal.png"), contentSized: true)
        navigation.showPreview()
        try await render(workbench(controller), size: NSSize(width: 980, height: 1600), scheme: .light,
                         at: output.appendingPathComponent("preview-light.png"), windowChrome: true)
        try await render(workbench(controller), size: NSSize(width: 780, height: 900), scheme: .dark,
                         at: output.appendingPathComponent("preview-narrow-dark.png"), windowChrome: true)
        navigation.showPlan()
        try await render(workbench(controller), size: NSSize(width: 980, height: 720), scheme: .light,
                         at: output.appendingPathComponent("dates.png"), windowChrome: true)
        try await render(workbench(controller), size: NSSize(width: 780, height: 640), scheme: .dark,
                         at: output.appendingPathComponent("plan-narrow.png"), windowChrome: true)
        var fullPins = snapshot
        fullPins.countdowns.append(CountdownRecord(title: "项目交付", startDay: CalendarDay(year: 2026, month: 10, day: 1),
                                                   targetDay: CalendarDay(year: 2026, month: 11, day: 14), isPinned: false))
        let fullPinsController = try SessionController(store: MemorySessionStore(snapshot: fullPins), clock: clock)
        try await render(workbench(fullPinsController), size: NSSize(width: 780, height: 720), scheme: .light,
                         at: output.appendingPathComponent("dates-pin-full.png"), windowChrome: true)
        navigation.page = .overview
        try await render(CountdownEditor(controller: controller, plan: plan, record: snapshot.countdowns[0]), size: NSSize(width: FocusDesign.editorWidth, height: 500), scheme: .light, at: output.appendingPathComponent("date-editor.png"), contentSized: true)
        navigation.addCountdown(in: snapshot, now: now)
        let editor = try #require(navigation.planEditor)
        guard case .countdown(let newCountdown) = editor else { return }
        navigation.planEditor = nil
        navigation.page = .overview
        try await render(CountdownEditor(controller: controller, plan: plan, record: newCountdown),
                         size: NSSize(width: FocusDesign.editorWidth, height: 500), scheme: .light,
                         at: output.appendingPathComponent("date-new-pin-full.png"), contentSized: true)
        try await render(InterfacePreviewView(initialScenario: .longContent, initialCompact: true, initialSection: .records),
                         size: NSSize(width: 560, height: 1500), scheme: .light,
                         at: output.appendingPathComponent("preview-long-content.png"))
        try await render(InterfacePreviewView(initialScenario: .fullPins, initialAppearance: .dark, initialSection: .plan),
                         size: NSSize(width: 980, height: 1400), scheme: .dark,
                         at: output.appendingPathComponent("preview-full-pins.png"))
        try await render(CountdownEditor(controller: controller, plan: plan, record: snapshot.countdowns[0],
                                         previewFixtures: .init(showStartDate: true)),
                         size: NSSize(width: FocusDesign.editorWidth, height: 540), scheme: .light,
                         at: output.appendingPathComponent("sheet-countdown-expanded.png"), contentSized: true)
        var archivedSnapshot = snapshot
        archivedSnapshot.countdowns = snapshot.countdowns.map { record in
            var archived = record
            archived.isArchived = true
            archived.isPinned = false
            return archived
        }
        let archivedController = try SessionController(store: MemorySessionStore(snapshot: archivedSnapshot), clock: clock)
        navigation.showPlan()
        try await render(workbench(archivedController),
                         size: NSSize(width: 980, height: 720), scheme: .light,
                         at: output.appendingPathComponent("dates-archived.png"), windowChrome: true)
        let toolbarControls = HStack(spacing: 16) {
            Picker("回顾时段", selection: .constant(ReviewPeriod.recent)) {
                ForEach(ReviewPeriod.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            ReviewCategoryPicker(snapshot: snapshot, selection: .constant(.all)).fixedSize()
            ReviewCategoryPicker(snapshot: snapshot, selection: .constant(.category(snapshot.categories[0].id))).fixedSize()
        }.padding(16)
        try await render(toolbarControls, size: NSSize(width: 588, height: 66), scheme: .light,
                         at: output.appendingPathComponent("toolbar-controls.png"))
        let boundary = DayBoundary(snapshot)
        try await render(HStack {
            ReviewDateButton(date: now.addingTimeInterval(-86400), now: now, boundary: boundary, select: { _ in })
            ReviewDayControls(date: now.addingTimeInterval(-86400), now: now, boundary: boundary, select: { _ in })
        }, size: NSSize(width: 300, height: 55), scheme: .light,
                         at: output.appendingPathComponent("date-navigation.png"))
        try await render(ReviewCalendar(date: now, now: now, boundary: boundary, select: { _ in }),
                         size: NSSize(width: 300, height: 300), scheme: .light, at: output.appendingPathComponent("calendar.png"))
        navigation.showSettings()
        try await render(workbench(controller), size: NSSize(width: 980, height: 780), scheme: .light,
                         at: output.appendingPathComponent("settings.png"), windowChrome: true)
        try await render(workbench(controller), size: NSSize(width: 780, height: 640), scheme: .light,
                         at: output.appendingPathComponent("settings-narrow.png"), windowChrome: true)
        navigation.showDay(now)
        try await render(workbench(controller), size: NSSize(width: 980, height: 650), scheme: .light,
                         at: output.appendingPathComponent("settings-after-records.png"), windowChrome: true,
                         transition: { navigation.showSettings() })
        try await render(workbench(controller), size: NSSize(width: 780, height: 640), scheme: .light,
                         at: output.appendingPathComponent("records-after-settings.png"), windowChrome: true,
                         transition: { navigation.showDay(now) })
        navigation.showDay(now, sessionID: snapshot.sessions.last?.id)
        try await render(workbench(controller), size: NSSize(width: 980, height: 650), scheme: .light, at: output.appendingPathComponent("records.png"), windowChrome: true)
        navigation.showDay(testDate("2026-10-28T07:25:00Z"))
        try await render(workbench(controller), size: NSSize(width: 900, height: 650),
                         scheme: .light, at: output.appendingPathComponent("records-compact.png"), windowChrome: true)
        try await render(workbench(controller), size: NSSize(width: 1280, height: 650),
                         scheme: .dark, at: output.appendingPathComponent("records-wide-dark.png"), windowChrome: true)
        for width in [780.0, 840.0] {
            try await render(workbench(controller),
                             size: NSSize(width: width, height: 540), scheme: .light,
                             at: output.appendingPathComponent("records-narrow-\(Int(width)).png"), windowChrome: true)
        }
        var longSnapshot = snapshot
        longSnapshot.categories[0].name = "一个用于检查工具栏收缩的超长分类名称"
        let longController = try SessionController(store: MemorySessionStore(snapshot: longSnapshot), clock: clock)
        navigation.filter = .category(longSnapshot.categories[0].id)
        try await render(workbench(longController),
                         size: NSSize(width: 780, height: 540), scheme: .light,
                         at: output.appendingPathComponent("records-long-category.png"), windowChrome: true)
        try await render(workbench(longController),
                         size: NSSize(width: 980, height: 540), scheme: .light,
                         at: output.appendingPathComponent("records-long-category-wide.png"), windowChrome: true)
        navigation.filter = .all
        try await render(workbench(controller),
                         size: NSSize(width: 980, height: 540), scheme: .light,
                         at: output.appendingPathComponent("records-resize-expanded.png"), windowChrome: true,
                         initialSize: NSSize(width: 780, height: 540))
        try await render(workbench(controller),
                         size: NSSize(width: 780, height: 540), scheme: .light,
                         at: output.appendingPathComponent("records-resize-contracted.png"), windowChrome: true,
                         initialSize: NSSize(width: 980, height: 540))
        try controller.resume()
        clock.advance(100)
        try await render(MenuPanel(controller: controller, navigation: navigation), size: NSSize(width: 360, height: 570), scheme: .light, at: output.appendingPathComponent("panel-running.png"))
        let ended = try #require(controller.currentSession)
        try controller.end()
        let completion = SessionCompletion()
        completion.show(ended)
        try await render(MenuPanel(controller: controller, navigation: navigation, completion: completion),
                         size: NSSize(width: 360, height: 570), scheme: .light,
                         at: output.appendingPathComponent("panel-ended.png"))
        completion.show(ended)
        completion.beginEditing()
        try await render(MenuPanel(controller: controller, navigation: navigation, completion: completion),
                         size: NSSize(width: 360, height: 600), scheme: .light,
                         at: output.appendingPathComponent("panel-note.png"))
        try await render(MenuPanel(controller: controller, navigation: navigation), size: NSSize(width: 360, height: 570), scheme: .light, at: output.appendingPathComponent("panel-idle.png"))
        var singleDate = snapshot
        singleDate.countdowns = [snapshot.countdowns[0]]
        singleDate.countdowns[0].title = "福建专升本高等数学阶段复习与模拟考试"
        let singleController = try SessionController(store: MemorySessionStore(snapshot: singleDate), clock: clock)
        try await render(MenuPanel(controller: singleController, navigation: WorkbenchNavigation()),
                         size: NSSize(width: 360, height: 570), scheme: .light,
                         at: output.appendingPathComponent("panel-one-date.png"))
        singleDate.countdowns = []
        let noDateController = try SessionController(store: MemorySessionStore(snapshot: singleDate), clock: clock)
        try await render(MenuPanel(controller: noDateController, navigation: WorkbenchNavigation()),
                         size: NSSize(width: 360, height: 520), scheme: .light,
                         at: output.appendingPathComponent("panel-no-dates.png"))
    }

    @Test("编辑弹层按内容收缩并限制长列表高度", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderEditors() async throws {
        guard let directory = ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] else { return }
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let now = testDate("2026-11-02T07:25:00Z")
        let snapshot = sample(now: now)
        let controller = try SessionController(store: MemorySessionStore(snapshot: snapshot), clock: TestClock(now: now))
        let plan = FocusPlanController(workspace: controller.workspace, now: { controller.now })
        let boundary = DayBoundary(snapshot)
        func capture<Content: View>(_ content: Content, name: String, width: CGFloat, scheme: ColorScheme) async throws {
            try await render(content, size: NSSize(width: width, height: 540), scheme: scheme,
                             at: output.appendingPathComponent("\(name).png"), contentSized: true)
        }
        for scheme in [ColorScheme.light, .dark] {
            let suffix = scheme == .light ? "light" : "dark"
            try await capture(CountdownEditor(controller: controller, plan: plan, record: snapshot.countdowns[0]),
                              name: "sheet-countdown-\(suffix)", width: FocusDesign.editorWidth, scheme: scheme)
            try await capture(DailyGoalEditor(controller: controller, plan: plan),
                              name: "sheet-goal-\(suffix)", width: FocusDesign.editorWidth, scheme: scheme)
            try await capture(SessionEditor(controller: controller, target: .manual(on: now, now: now, boundary: boundary)),
                              name: "sheet-manual-\(suffix)", width: FocusDesign.recordEditorWidth, scheme: scheme)
            try await capture(SessionEditor(controller: controller, target: SessionEditorTarget(session: snapshot.sessions.last!)),
                              name: "sheet-session-\(suffix)", width: FocusDesign.recordEditorWidth, scheme: scheme)
            try await capture(NoteEditor(controller: controller, session: snapshot.sessions.last!),
                              name: "sheet-note-\(suffix)", width: FocusDesign.editorWidth, scheme: scheme)
            var longNote = snapshot.sessions.last!
            longNote.note = (1...40).map { "进展 \($0)：记录推导过程，下次从这里继续。" }.joined(separator: "\n")
            try await capture(NoteEditor(controller: controller, session: longNote),
                              name: "sheet-note-long-\(suffix)", width: FocusDesign.editorWidth, scheme: scheme)
        }
        try await capture(RecoveryEditor(controller: controller), name: "sheet-recovery", width: FocusDesign.recordEditorWidth, scheme: .light)
        let backup = try BackupService(directory: output.appendingPathComponent("ImportBackups"))
        let prepared = PreparedImport(candidate: snapshot, original: snapshot,
                                      protectionURL: output.appendingPathComponent("protection.json"), fileName: "FocusDesk.json")
        try await capture(ImportReview(controller: controller, backup: backup, prepared: prepared, onComplete: {}),
                          name: "sheet-import", width: FocusDesign.recordEditorWidth, scheme: .light)
        var longFields = snapshot
        longFields.categories[0].name = "数学与专业课程分类名称很长时仍需保留右侧选择入口"
        longFields.categories[0].isArchived = true
        var longSession = snapshot.sessions.last!
        longSession.title = "这是一条用于检查右对齐输入和长事项编辑行为的完整记录名称"
        longSession.segments = Array(longSession.segments.prefix(1))
        let longController = try SessionController(store: MemorySessionStore(snapshot: longFields), clock: TestClock(now: now))
        try await capture(SessionEditor(controller: longController, target: SessionEditorTarget(session: longSession)),
                          name: "sheet-session-long-fields", width: FocusDesign.recordEditorWidth, scheme: .light)
        var many = snapshot
        for index in 1...20 {
            many.categories.append(CategoryRecord(name: "分类 \(index)", createdAt: now, updatedAt: now))
        }
        let manyController = try SessionController(store: MemorySessionStore(snapshot: many), clock: TestClock(now: now))
        try await capture(DailyGoalEditor(controller: manyController,
                                         plan: FocusPlanController(workspace: manyController.workspace, now: { now })),
                          name: "sheet-goal-many", width: FocusDesign.editorWidth, scheme: .light)
        var session = snapshot.sessions.last!
        let segment = session.segments[0]
        session.segments = (0..<8).map { index in
            SegmentRecord(sessionID: session.id,
                          startedAt: segment.startedAt.addingTimeInterval(Double(index) * -3600),
                          endedAt: segment.startedAt.addingTimeInterval(Double(index) * -3600 + 1200))
        }
        var disabledGoal = snapshot
        disabledGoal.dailyGoal?.isEnabled = false
        let disabledController = try SessionController(store: MemorySessionStore(snapshot: disabledGoal), clock: TestClock(now: now))
        try await capture(DailyGoalEditor(controller: disabledController,
                                         plan: FocusPlanController(workspace: disabledController.workspace, now: { now })),
                          name: "sheet-goal-disabled", width: FocusDesign.editorWidth, scheme: .light)
        for width in [340.0, 700.0] {
            let detail = SessionDetail(controller: controller, session: session, selectedDate: now, onEdit: {}, onDelete: {})
                .groupBoxStyle(FocusGroupBoxStyle())
            try await render(detail, size: NSSize(width: width, height: 540), scheme: .light,
                             at: output.appendingPathComponent("detail-many-\(Int(width)).png"), scrollToEnd: true)
        }
        controller.errorMessage = "结束时间必须晚于开始时间。请调整片段后重新保存。"
        try await capture(SessionEditor(controller: controller, target: SessionEditorTarget(session: session)),
                          name: "sheet-session-many-error", width: FocusDesign.recordEditorWidth, scheme: .light)
        controller.errorMessage = [
            "无法保存这条记录。当前草稿已保留。",
            "起止时间不得重叠，也不能超过当前时间。",
            "请检查每个专注片段的日期和时间。",
            "修改后可以再次保存，也可以取消返回记录页。",
            "关闭错误提示不会清空当前输入。"
        ].joined(separator: "\n")
        try await capture(SessionEditor(controller: controller, target: SessionEditorTarget(session: session)),
                          name: "sheet-session-multiline-error", width: FocusDesign.recordEditorWidth, scheme: .light)
    }

    @Test("滚动表单左右等距且卡片只保留一层内边距", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderSymmetricMargins() async throws {
        let directory = try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"])
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        let now = testDate("2026-11-02T07:25:00Z")
        let controller = try SessionController(store: MemorySessionStore(snapshot: sample(now: now)), clock: TestClock(now: now))
        for rowCount in [1, 12] {
            let frames = LayoutFrames()
            let content = EditorSheet(title: "间距检查", controller: controller, width: FocusDesign.recordEditorWidth) {
                VStack(spacing: FocusDesign.Space.row) {
                    ForEach(0..<rowCount, id: \.self) { index in
                        FocusSurface {
                            Text("专注片段 \(index + 1)")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                    if index == 0 { frames.text = $0 }
                                }
                        }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            if index == 0 { frames.card = $0 }
                        }
                    }
                }
            } actions: {
                Spacer()
                Button("取消") {}
                Button("保存记录") {}
            }
            try await render(content, size: NSSize(width: FocusDesign.recordEditorWidth, height: 540), scheme: .light,
                             at: output.appendingPathComponent("sheet-margins-\(rowCount).png"), contentSized: true)
            #expect(abs(frames.card.minX - FocusDesign.Space.page) < 1)
            #expect(abs(FocusDesign.recordEditorWidth - frames.card.maxX - FocusDesign.Space.page) < 1)
            #expect(abs(frames.text.minX - frames.card.minX - FocusDesign.Space.card) < 1)
            #expect(abs(frames.card.maxX - frames.text.maxX - FocusDesign.Space.card) < 1)
            #expect(abs(frames.text.minY - frames.card.minY - FocusDesign.Space.card) < 1)
            #expect(abs(frames.card.maxY - frames.text.maxY - FocusDesign.Space.card) < 1)
        }
    }

    private final class LayoutFrames {
        var card: CGRect = .zero
        var text: CGRect = .zero
    }

    @Test("时间轴内容与滚动条分别保留标准边距", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderTimelineMargins() async throws {
        let directory = try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"])
        let now = testDate("2026-11-05T12:00:00Z")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        for index in 0..<30 {
            let start = now.addingTimeInterval(Double(index - 30) * 120)
            snapshot.sessions.append(endedSession(title: "时间轴间距检查", start: start, end: start.addingTimeInterval(60)))
        }
        let timeline = ReviewDayTimeline(snapshot: snapshot, date: now, filter: .all, now: now,
                                         selectedSessionID: snapshot.sessions.first?.id, isRecovering: false,
                                         select: { _ in }, edit: { _ in }, delete: { _ in })
        for width in [240.0, 280.0, 420.0] {
            try await render(timeline, size: NSSize(width: width, height: 360), scheme: .light,
                             at: URL(fileURLWithPath: directory).appendingPathComponent("timeline-scroll-\(Int(width)).png"))
        }
    }

    private func render<Content: View>(_ content: Content, size requestedSize: NSSize, scheme: ColorScheme, at url: URL,
                                       windowChrome: Bool = false, initialSize: NSSize? = nil,
                                       transition: (() -> Void)? = nil, contentSized: Bool = false, scrollToEnd: Bool = false) async throws {
        var size = contentSized ? NSHostingView(rootView: content.environment(\.locale, Locale(identifier: "zh_CN"))).fittingSize : requestedSize
        let startingSize = initialSize ?? size
        let appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)!
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: startingSize), styleMask: windowChrome ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if windowChrome { window.toolbarStyle = .unified }
        NSApp.appearance = appearance
        window.appearance = appearance
        let hostingController = NSHostingController(rootView: content.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme).environment(\.locale, Locale(identifier: "zh_CN")))
        window.contentViewController = hostingController
        window.setContentSize(startingSize)
        let hosting = hostingController.view
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: startingSize)
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        transition?()
        window.setContentSize(size)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        if initialSize != nil || transition != nil {
            try await Task.sleep(for: .milliseconds(120))
            hosting.layoutSubtreeIfNeeded()
        }
        if contentSized {
            // 先让内容测量落地，再验证真实弹层尺寸，避免把初始最大高度当作固有尺寸。
            for _ in 0..<3 {
                size = hosting.fittingSize
                window.setContentSize(size)
                hosting.frame = NSRect(origin: .zero, size: size)
                hosting.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
            #expect(abs(size.width - requestedSize.width) < 1, "弹层宽度遵守编辑外壳约束")
            #expect(size.height > 100 && size.height <= 540, "滚动时动作仍留在最小工作台内")
            print("Editor layout \(url.lastPathComponent): \(size)")
            let scrolls = nativeScrollViews(in: hosting)
            let textViews = nativeTextViews(in: hosting).filter { !$0.isFieldEditor }
            #expect(scrolls.count == 1 + textViews.count, "外层只滚动表单；额外滚动区只属于原生多行编辑器")
            if url.lastPathComponent.hasPrefix("sheet-note-long-") {
                let editor = try #require(textViews.first)
                #expect(editor.string.components(separatedBy: "\n").count == 40, "长备注保留全部行，不按可见高度截断")
                #expect(editor.isEditable && editor.isSelectable, "长备注仍能编辑和选择")
            }
            print("Editor scroll views: \(scrolls.count), multiline editors: \(textViews.count)")
        }
        if scrollToEnd, let scroll = nativeScrollViews(in: hosting).first, let document = scroll.documentView {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.bounds.height - scroll.contentView.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
            hosting.layoutSubtreeIfNeeded()
        }
        window.displayIfNeeded()
        if url.lastPathComponent.hasPrefix("timeline-scroll-") {
            let scroll = try #require(nativeScrollViews(in: hosting).first)
            #expect(abs(scroll.frame.width - size.width) < 1, "滚动容器铺满时间轴列")
            print("Timeline margins width=\(scroll.frame.width) content=\(scroll.contentInsets) indicators=\(scroll.scrollerInsets)")
            #expect(abs(scroll.contentInsets.right - FocusDesign.Space.group) < 1)
            #expect(abs(scroll.contentInsets.right + scroll.scrollerInsets.right) < 1,
                    "滚动条贴齐列外缘，原生滚动条保留自身系统留白")
        }
        let captureView = windowChrome ? (window.contentView?.superview ?? hosting) : hosting
        if windowChrome {
            let toolbar = try #require(window.toolbar)
            #expect(window.titlebarSeparatorStyle == .none, "工作台不显示工具栏下方的分隔线")
            print("Toolbar layout \(url.lastPathComponent): \(toolbar.items.count) items")
            var frames: [String: NSRect] = [:]
            for item in toolbar.items {
                if let view = item.view {
                    let parent = try #require(view.superview)
                    // 防止控件垂直溢出工具栏，或与另一个控件重叠。
                    #expect(view.frame.width >= view.intrinsicContentSize.width - 0.5, "工具栏不得截断固有宽度的按钮标签")
                    #expect(view.frame.minY >= parent.bounds.minY)
                    #expect(view.frame.maxY <= parent.bounds.maxY)
                    let frame = view.convert(view.bounds, to: captureView)
                    print("  \(item.itemIdentifier.rawValue): window \(frame), intrinsic: \(view.intrinsicContentSize)")
                    if item.itemIdentifier.rawValue == "history.add" {
                        #expect(frame.midX > captureView.bounds.width * 0.75, "补记应留在工具栏右侧")
                    }
                    #expect(frame.minX >= captureView.bounds.minX - 0.5)
                    #expect(frame.maxX <= captureView.bounds.maxX + 0.5)
                    #expect(frames.values.allSatisfy { !$0.intersects(frame) }, "工具栏控件 \(item.itemIdentifier.rawValue) 与先前控件重叠：\(frame)")
                    frames[item.itemIdentifier.rawValue] = frame
                }
            }
            if url.lastPathComponent.hasPrefix("review-") || url.lastPathComponent.hasPrefix("records") {
                try verifyReviewToolbar(frames, toolbar: toolbar)
            }
            if url.lastPathComponent.hasPrefix("settings") {
                #expect(frames["settings.section"] != nil, "设置页在工具栏提供分区分段控件")
                #expect(frames.keys.allSatisfy { $0.contains("toggleSidebar") || $0 == "settings.section" },
                        "设置页不保留回顾工具栏")
            }
        }
        if windowChrome && url.lastPathComponent.hasPrefix("records") {
            func splitViews(in view: NSView) -> [NSSplitView] {
                ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap { splitViews(in: $0) }
            }
            let splits = splitViews(in: hosting)
            print("Record content native split views: \(splits.count)")
            #expect(splits.count <= 1, "记录内容不得嵌套原生分栏")
        }
        let representation = try #require(captureView.bitmapImageRepForCachingDisplay(in: captureView.bounds))
        appearance.performAsCurrentDrawingAppearance {
            captureView.cacheDisplay(in: captureView.bounds, to: representation)
        }
        let data = try #require(representation.representation(using: .png, properties: [:]))
        try data.write(to: url)
        window.contentViewController = nil
        window.close()
    }

    private func narrowToolbarSegments(in window: NSWindow, identifier: String) throws -> NSSegmentedControl {
        let toolbar = try #require(window.toolbar)
        let chrome = try #require(window.contentView?.superview)
        let item = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == identifier })
        let sidebar = try #require(toolbar.items.first { $0.itemIdentifier.rawValue.contains("toggleSidebar") })
        let itemView = try #require(item.view)
        let sidebarView = try #require(sidebar.view)
        #expect(toolbar.centeredItemIdentifiers.contains(item.itemIdentifier), "分段控件由系统居中")
        let frame = itemView.convert(itemView.bounds, to: chrome)
        #expect(frame.minX >= chrome.bounds.minX && frame.maxX <= chrome.bounds.maxX, "窄窗下不溢出窗口")
        #expect(frame.width >= itemView.intrinsicContentSize.width - 0.5, "窄窗下不截断分区名称")
        #expect(!frame.intersects(sidebarView.convert(sidebarView.bounds, to: chrome)), "不与侧栏按钮重叠")
        return try #require(nativeViews(NSSegmentedControl.self, in: itemView).first)
    }

    private func nativeViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { nativeViews(type, in: $0) }
    }

    private func nativeScrollViews(in view: NSView) -> [NSScrollView] { nativeViews(NSScrollView.self, in: view) }
    private func nativeTextViews(in view: NSView) -> [NSTextView] { nativeViews(NSTextView.self, in: view) }

    /// 按从上到下的行顺序返回原生控件。
    private func rows<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        nativeViews(type, in: root).sorted {
            let first = $0.convert($0.bounds, to: root), second = $1.convert($1.bounds, to: root)
            return root.isFlipped ? first.minY < second.minY : first.minY > second.minY
        }
    }

    /// 离屏承载：窗口不显示、不成为 key，只供读取原生控件。
    private func host<Content: View>(_ content: Content, size: NSSize, windowChrome: Bool = false) -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: windowChrome ? [.titled, .closable, .resizable, .fullSizeContentView] : [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if windowChrome { window.toolbarStyle = .unified }
        let controller = NSHostingController(rootView: content.environment(\.locale, Locale(identifier: "zh_CN")))
        window.contentViewController = controller
        window.setContentSize(size)
        return (window, controller.view)
    }

    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        view.layoutSubtreeIfNeeded()
    }

    private func verifyReviewToolbar(_ frames: [String: NSRect], toolbar: NSToolbar) throws {
        let category = try #require(frames["review.category.full"] ?? frames["review.category.compact"])
        let time: NSRect
        if let period = frames["review.period"] {
            time = period
            #expect(frames["history.add"] == nil, "概览只浏览统计，不显示补记")
        } else {
            let add = try #require(frames["history.add"])
            let date = try #require(frames["history.date.full"] ?? frames["history.date.compact"])
            let days = try #require(frames["history.dayNavigation"])
            let copy = try #require(frames["history.copy"])
            #expect(date.maxX <= days.minX, "当前日期在前，翻日操作在后")
            #expect(days.minX - date.maxX < days.height, "日期与翻日保持相邻")
            #expect(copy.maxX <= add.minX, "复制在前，补记位于最右侧")
            time = date.union(days)
            #expect(time.maxX < add.minX, "记录操作位于时间导航右侧")
        }
        #expect(category.maxX < time.minX, "分类筛选位于时间导航左侧")

        let timeIDs = frames.keys.filter { $0 == "review.period" || $0.hasPrefix("history.date.") || $0 == "history.dayNavigation" }
        let centered = Set(toolbar.centeredItemIdentifiers.map(\.rawValue))
        #expect(Set(timeIDs).isSubset(of: centered), "时间导航由系统统一居中")
    }

    private func sample(now: Date) -> WorkspaceSnapshot {
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        let calendar = TimeMath.calendar(timeZone: zone)
        let math = CategoryRecord(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "数学", createdAt: now, updatedAt: now)
        let english = CategoryRecord(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "英语", createdAt: now, updatedAt: now)
        let coding = CategoryRecord(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "开发", createdAt: now, updatedAt: now)
        var snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: zone.identifier, categories: [math, english, coding])
        for index in 1...6 {
            let day = calendar.date(byAdding: .day, value: -index, to: calendar.startOfDay(for: now))!
            let start = day.addingTimeInterval(9 * 3600)
            snapshot.sessions.append(endedSession(title: "高等数学 · 极限与连续", start: start, end: start.addingTimeInterval(Double([0, 7200, 5400, 8400, 3600, 6100, 7800][index])), categoryID: math.id))
            let afternoon = day.addingTimeInterval(14 * 3600)
            snapshot.sessions.append(endedSession(title: "单词复习", start: afternoon, end: afternoon.addingTimeInterval(Double(index) * 650 + 2400), categoryID: english.id))
        }
        snapshot.sessions.append(endedSession(title: "英语 · 单词与阅读", start: now.addingTimeInterval(-14000), end: now.addingTimeInterval(-8800), categoryID: english.id))
        var current = SessionRecord(title: "高等数学 · 极限与连续", categoryID: math.id, note: "例题 12 已完成，下次从第 48 页继续。", status: .paused, createdAt: now.addingTimeInterval(-8000), updatedAt: now.addingTimeInterval(-300))
        current.segments = [
            SegmentRecord(sessionID: current.id, startedAt: now.addingTimeInterval(-8000), endedAt: now.addingTimeInterval(-5000)),
            SegmentRecord(sessionID: current.id, startedAt: now.addingTimeInterval(-4600), endedAt: now.addingTimeInterval(-300))
        ]
        snapshot.sessions.append(current)
        snapshot.dailyGoal = DailyGoal(categoryIDs: [math.id, english.id])
        snapshot.countdowns = [
            CountdownRecord(title: "大学英语四级", startDay: CalendarDay(year: 2026, month: 9, day: 1), targetDay: CalendarDay(year: 2026, month: 12, day: 12)),
            CountdownRecord(title: "专升本 · 阶段复习", startDay: CalendarDay(year: 2026, month: 10, day: 1), targetDay: CalendarDay(year: 2027, month: 3, day: 20))
        ]
        return snapshot
    }
}
