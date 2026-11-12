/**
 * [INPUT]: 依赖计时控制器、工作区替换标识、结束草稿、提醒外壳回调与 CategoryMenuLabel 的色点选项。
 * [OUTPUT]: 提供即时计时、提醒事实、明日草稿与备注；普通浮窗只显示计时和今日摘要。
 *           分类选择与最近事项的菜单选项带分类色点。
 * [POS]: 原按钮成功后回报动作；替换工作区后清除旧草稿，窗口模式交回外壳。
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

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.group) {
                    if let statusState, let prompt = statusState.visiblePrompt {
                        MenuReminderHeader(state: statusState, prompt: prompt, action: onReminderAction)
                        Divider()
                    }
                    if controller.isRecovering { recoveryNotice }
                    else if controller.currentSession != nil {
                        CurrentSessionPanel(controller: controller, onEnd: completion.show, onReminderAction: onReminderAction)
                    } else if completion.isEditing {
                        CompletionNoteEditor(controller: controller, completion: completion)
                    } else {
                        startForm
                        if completion.sessionID != nil { completionReceipt }
                    }
                    ControllerErrorNotice(controller: controller)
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
                .padding(.horizontal, FocusDesign.PanelSpace.edge)
                .padding(.top, FocusDesign.PanelSpace.edge)
                .padding(.bottom, FocusDesign.PanelSpace.group)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(600, max(300, (NSScreen.main?.visibleFrame.height ?? 900) - 150)))
            .fixedSize(horizontal: false, vertical: true)
            footer
        }
        .frame(width: 360)
        .background(WindowAttachment { panelWindow.window = $0 })
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: completion.isEditing)
        .onAppear {
            prefillReminderTitle()
            focusStartTitle()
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
                Label("开始专注", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large).buttonBorderShape(.capsule)
            .disabled(controller.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .keyboardShortcut(statusState?.isEditingNextFirstTask == true && statusState?.mode == .reminder ? nil : .defaultAction)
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

    private func openWorkbench() {
        if let closePanelAction { closePanelAction() }
        else { panelWindow.window?.orderOut(nil); dismiss() }
        if let openWorkbenchAction { openWorkbenchAction() }
        else { openWindow(id: "workbench") }
        NSApp.activate(ignoringOtherApps: true)
    }
}
