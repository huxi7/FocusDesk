/**
 * [INPUT]: 依赖计时控制器、工作区替换标识、结束草稿、提醒外壳回调与 CategoryMenuLabel 的色点选项。
 * [OUTPUT]: 提供即时计时、提醒主体与备注；普通浮窗显示计时、今日摘要与倒计时。
 *           分类选择与最近事项的菜单选项带分类色点。把外壳给出的收束动作转交今日目标卡。
 * [POS]: 原按钮成功后回报动作；替换工作区后清除旧草稿，窗口模式交回外壳。
 *        开工与暂停保留计时动作。收工交给独立小卡，按内容取尺寸。
 *        提醒与开始表单同页，提醒到开工之间没有多余的一步；有建议事项时主按钮写出事项名。
 *        收束动作默认为空，入口不出现；浮窗不呈现仪式，先收起自己，再转交意图。
 *        每次打开都把键盘焦点交给事项名称；请求晚一轮主循环发出，避开系统对旧焦点状态的清理。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

struct MenuPanel: View {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @ViewState var completion = SessionCompletion()
    var statusState: StatusPanelState? = nil
    var onReminderAction: (ReminderAction) -> Void = { _ in }
    var openWorkbenchAction: (() -> Void)? = nil
    var closePanelAction: (() -> Void)? = nil
    /// 今日目标卡“收束今天”的动作；nil 时入口不出现。
    var wrapUpTodayAction: (() -> Void)? = nil
    @ViewState private var panelWindow = WindowReference()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var titleFocused: Bool

    /// 提醒模式下的提醒内容；普通模式为 nil。
    private var reminder: ReminderPrompt? { statusState?.visiblePrompt }

    /// 提醒模式且已有事项名时，主按钮写出事项名：一眼确认，一击开工。
    private var startTitle: String {
        let title = controller.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return reminder == nil || title.isEmpty ? "开始专注" : "开始「\(title)」"
    }

    var body: some View {
        ZStack {
            if let reminder, reminder.kind == .wrapUp {
                WrapUpReminderCard(prompt: reminder, close: { onReminderAction(reminder.closeAction) })
            } else {
                timerPanel
            }
        }
        .background(WindowAttachment { panelWindow.window = $0 })
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: completion.isEditing)
        .onAppear {
            prefillReminderTitle()
            // 再次打开时，焦点状态还停在上次的 true，系统在本轮出现结束后才清掉它。
            // 请求放到下一轮主循环，才是一次真正的变化，输入框每次打开都取得焦点。
            Task { @MainActor in focusStartTitle() }
        }
        .onChange(of: controller.currentSession?.id) { _, id in
            if id == nil { focusStartTitle() }
            else { statusState?.resetStartTitleEditing() }
        }
        .onChange(of: completion.isEditing) { _, editing in
            if !editing { focusStartTitle() }
        }
        .onChange(of: controller.workspace.replacementID) { _, _ in
            statusState?.resetWorkspaceDrafts()
            completion.clear()
        }
        .onChange(of: statusState?.prompt) { _, _ in prefillReminderTitle() }
        .onChange(of: statusState?.focusRequest) { _, _ in focusStartTitle() }
        .onDisappear { completion.expire() }
        .task(id: completion.sessionID) {
            guard completion.sessionID != nil else { return }
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            completion.expire()
        }
    }

    private var timerPanel: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.group) {
                    if let reminder {
                        MenuReminderHeader(prompt: reminder, action: onReminderAction)
                        Divider()
                    }
                    timerContent
                    ControllerErrorNotice(controller: controller)
                    if reminder == nil {
                        Divider()
                        TodayGoalPanel(controller: controller, editGoal: {
                            navigation.showGoalEditor()
                            openWorkbench()
                        }, openToday: {
                            navigation.showDay(controller.now, filter: .all)
                            openWorkbench()
                        }, wrapUpToday: wrapUpTodayAction.map { action in
                            // 仪式面板不与日常浮窗叠放：先收起浮窗，再交出收束意图。
                            { closePanel(); action() }
                        })
                        if controller.snapshot.countdowns.contains(where: { $0.isPinned && !$0.isArchived }) {
                            Divider()
                            CountdownPreview(controller: controller, navigation: navigation, openDates: openWorkbench)
                        }
                    }
                }
                .padding(.horizontal, FocusDesign.PanelSpace.edge)
                .padding(.top, FocusDesign.PanelSpace.edge)
                .padding(.bottom, reminder == nil ? FocusDesign.PanelSpace.group : FocusDesign.PanelSpace.edge)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(600, max(300, (NSScreen.main?.visibleFrame.height ?? 900) - 150)))
            .fixedSize(horizontal: false, vertical: true)
            if reminder == nil { footer }
        }
        .frame(width: 360)
    }

    @ViewBuilder private var timerContent: some View {
        if controller.isRecovering { recoveryNotice }
        else if controller.currentSession != nil {
            CurrentSessionPanel(controller: controller, onEnd: completion.show, onReminderAction: onReminderAction)
        } else if completion.isEditing {
            CompletionNoteEditor(controller: controller, completion: completion)
        } else {
            startForm
            if completion.sessionID != nil { completionReceipt }
        }
    }

    private var startForm: some View {
        VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.row) {
            TextField("事项名称", text: Binding(get: { controller.draftTitle }, set: {
                controller.draftTitle = $0
                statusState?.markStartTitleEdited()
            }))
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
                .controlSize(.large)
                .accessibilityLabel("事项名称").accessibilityIdentifier("session.titleField")
                .onSubmit(start)
            HStack {
                CategoryPicker(selection: $controller.draftCategoryID, categories: controller.snapshot.categories)
                Spacer()
                recentMenu
            }.font(.callout)
            Button(action: start) {
                Label(startTitle, systemImage: "play.fill").lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large).buttonBorderShape(.capsule)
            .disabled(controller.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("session.start")
        }
    }

    private var completionReceipt: some View {
        HStack(spacing: 10) {
            Label("已结束", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
            Text(completion.title).lineLimit(1).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("备注") { completion.beginEditing() }
                .accessibilityIdentifier("completion.addNote")
            Button("收起", systemImage: "xmark") { completion.clear() }
                .labelStyle(.iconOnly).help("收起结束提示")
                .accessibilityIdentifier("completion.dismiss")
        }
        .font(.caption).buttonStyle(.borderless)
    }

    private var recentMenu: some View {
        Menu("最近事项") {
            ForEach(recentSessions) { session in
                Button {
                    controller.draftTitle = session.title
                    controller.draftCategoryID = controller.snapshot.categories.first { $0.id == session.categoryID && !$0.isArchived }?.id
                    titleFocused = true
                } label: {
                    CategoryMenuLabel("\(session.title) · \(FocusPresentation.categoryName(session.categoryID, in: controller.snapshot))",
                                      token: CategoryColor.token(for: session.categoryID, in: controller.snapshot))
                }
            }
        }
        .menuStyle(.borderlessButton).fixedSize().disabled(recentSessions.isEmpty)
        .accessibilityIdentifier("session.recent")
    }

    private var recentSessions: [SessionRecord] {
        var seen = Set<String>()
        return Array(controller.snapshot.sessions.sorted {
            ($0.segments.map(\.startedAt).max() ?? $0.createdAt) > ($1.segments.map(\.startedAt).max() ?? $1.createdAt)
        }.filter { seen.insert("\($0.title)\u{0}\($0.categoryID?.uuidString ?? "")").inserted }.prefix(8))
    }

    private var recoveryNotice: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("待确认时间", systemImage: "clock.badge.exclamationmark").font(.headline)
            Text("待确认时间暂未计入统计。")
                .font(.callout).foregroundStyle(.secondary)
            if let session = controller.currentSession { Text(session.title).font(.title3) }
            Button("核对时间") {
                navigation.showDay(controller.now, sessionID: controller.currentSession?.id)
                openWorkbench()
            }.buttonStyle(.glassProminent).accessibilityIdentifier("recovery.open")
        }
    }

    private var footer: some View {
        HStack(spacing: FocusDesign.PanelSpace.group) {
            Button("打开工作台", systemImage: "macwindow", action: openWorkbench)
                .accessibilityIdentifier("workbench.open")
            Spacer()
            Button("退出") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command).accessibilityIdentifier("application.quit")
        }
        .font(.callout).buttonStyle(.borderless)
        .padding(.horizontal, FocusDesign.PanelSpace.edge)
        .padding(.bottom, FocusDesign.PanelSpace.edge)
    }

    private func start() {
        guard !controller.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if MenuSessionActions.start(controller, onSuccess: onReminderAction) {
            statusState?.resetStartTitleEditing()
            completion.clear()
        }
    }

    private func prefillReminderTitle() {
        guard let statusState, controller.currentSession == nil else { return }
        controller.draftTitle = statusState.prefillingStartTitle(controller.draftTitle)
    }

    private func focusStartTitle() {
        guard statusState?.mode != .reminder, controller.currentSession == nil,
              !controller.isRecovering, !completion.isEditing else { return }
        titleFocused = true
    }

    private func closePanel() {
        if let closePanelAction { closePanelAction() }
        else { panelWindow.window?.orderOut(nil); dismiss() }
    }

    private func openWorkbench() {
        closePanel()
        if let openWorkbenchAction { openWorkbenchAction() }
        else { openWindow(id: "workbench") }
        NSApp.activate(ignoringOtherApps: true)
    }
}
