/**
 * [INPUT]: 依赖 L10n 的中英文文案、计时控制器、工作区替换标识、结束草稿、提醒外壳回调与 CategoryMenuLabel 的色点选项。
 * [OUTPUT]: 提供即时计时、提醒主体与备注；普通浮窗显示计时、今日摘要与倒计时。
 *           分类选择与最近事项的菜单选项带分类色点，菜单底部直达工作台管理列表。
 * [POS]: 原按钮成功后回报动作；替换工作区后清除旧草稿，窗口模式交回外壳。
 *        开工与暂停保留计时动作。收工交给独立小卡，按内容取尺寸。
 *        提醒与开始表单同页，提醒到开工之间没有多余的一步；有建议事项时主按钮写出事项名。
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
    @ViewState private var panelWindow = WindowReference()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var titleFocused: Bool

    /// 提醒模式下的提醒内容；普通模式为 nil。
    private var reminder: ReminderPrompt? { statusState?.visiblePrompt }

    /// 提醒模式且已有事项名时，主按钮写出事项名：一眼确认，一击开工。
    private var startTitle: String {
        let title = controller.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return reminder == nil || title.isEmpty ? L10n.text("开始专注", "Start session") : L10n.text("开始「\(title)」", "Start “\(title)”")
    }

    var body: some View {
        ZStack {
            if let reminder, reminder.kind == .wrapUp {
                WrapUpReminderCard(prompt: reminder, close: { onReminderAction(reminder.closeAction) })
            } else {
                timerPanel
            }
        }
        .environment(\.locale, AppLanguage.current.locale)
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
            TextField(L10n.text("事项名称", "Task name"), text: Binding(get: { controller.draftTitle }, set: {
                controller.draftTitle = $0
                statusState?.markStartTitleEdited()
            }))
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
                .controlSize(.large)
                .accessibilityLabel(L10n.text("事项名称", "Task name")).accessibilityIdentifier("session.titleField")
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
            Label(L10n.text("已结束", "Ended"), systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
            Text(completion.title).lineLimit(1).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(L10n.text("备注", "Note")) { completion.beginEditing() }
                .accessibilityIdentifier("completion.addNote")
            Button(L10n.text("收起", "Dismiss"), systemImage: "xmark") { completion.clear() }
                .labelStyle(.iconOnly).help(L10n.text("收起结束提示", "Dismiss session summary"))
                .accessibilityIdentifier("completion.dismiss")
        }
        .font(.caption).buttonStyle(.borderless)
    }

    private var recentMenu: some View {
        let items = controller.snapshot.recentItems.prefix(RecentItem.menuLimit)
        return Menu(L10n.text("最近事项", "Recent tasks")) {
            if items.isEmpty { Text(L10n.text("暂无最近事项", "No recent tasks")) }
            ForEach(items) { item in
                Button {
                    controller.draftTitle = item.id.title
                    controller.draftCategoryID = controller.snapshot.categories.first { $0.id == item.id.categoryID && !$0.isArchived }?.id
                    statusState?.markStartTitleEdited()
                    titleFocused = true
                } label: {
                    CategoryMenuLabel("\(item.id.title) · \(FocusPresentation.categoryName(item.id.categoryID, in: controller.snapshot))",
                                      token: CategoryColor.token(for: item.id.categoryID, in: controller.snapshot))
                }
            }
            Divider()
            Button(L10n.text("管理最近事项…", "Manage recent tasks…")) {
                navigation.showRecentItems()
                openWorkbench()
            }
            .accessibilityIdentifier("session.manageRecents")
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityIdentifier("session.recent")
    }

    private var recoveryNotice: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L10n.text("待确认时间", "Time to review"), systemImage: "clock.badge.exclamationmark").font(.headline)
            Text(L10n.text("待确认时间暂未计入统计。", "This time won’t count toward your totals until you confirm it."))
                .font(.callout).foregroundStyle(.secondary)
            if let session = controller.currentSession { Text(session.title).font(.title3) }
            Button(L10n.text("核对时间", "Review time")) {
                navigation.showDay(controller.now, sessionID: controller.currentSession?.id)
                openWorkbench()
            }.buttonStyle(.glassProminent).accessibilityIdentifier("recovery.open")
        }
    }

    private var footer: some View {
        HStack(spacing: FocusDesign.PanelSpace.group) {
            Button(L10n.text("打开工作台", "Open dashboard"), systemImage: "macwindow", action: openWorkbench)
                .accessibilityIdentifier("workbench.open")
            Spacer()
            Button(L10n.text("退出", "Quit")) { NSApp.terminate(nil) }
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
