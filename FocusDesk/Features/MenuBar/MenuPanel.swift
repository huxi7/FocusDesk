/**
 * [INPUT]: 依赖 FocusDesign、计时控制器、结束反馈、工作台导航与所属窗口引用。
 * [OUTPUT]: 提供即时计时、备注与置顶倒计时；外边距左右 20 点、上下 16 点。
 * [POS]: 当前计时优先；目标与日期摘要直达同一工作台，保留系统材质。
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
    @ViewState private var panelWindow = WindowReference()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.group) {
                    if controller.isRecovering { recoveryNotice }
                    else if controller.currentSession != nil {
                        CurrentSessionPanel(controller: controller, onEnd: completion.show)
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
                .padding(.horizontal, FocusDesign.PanelSpace.horizontalEdge)
                .padding(.top, FocusDesign.PanelSpace.verticalEdge)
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
            if controller.currentSession == nil && !controller.isRecovering && !completion.isEditing {
                titleFocused = true
            }
        }
        .onChange(of: controller.currentSession?.id) { _, id in
            if id == nil && !completion.isEditing { titleFocused = true }
        }
        .onChange(of: completion.isEditing) { _, editing in
            if !editing && controller.currentSession == nil { titleFocused = true }
        }
        .onDisappear { completion.expire() }
        .task(id: completion.sessionID) {
            guard completion.sessionID != nil else { return }
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            completion.expire()
        }
    }

    private var startForm: some View {
        VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.row) {
            TextField("事项名称", text: $controller.draftTitle)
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
            .keyboardShortcut(.defaultAction).accessibilityIdentifier("session.start")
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
                Button("\(session.title) · \(FocusPresentation.categoryName(session.categoryID, in: controller.snapshot))") {
                    controller.draftTitle = session.title
                    controller.draftCategoryID = controller.snapshot.categories.first { $0.id == session.categoryID && !$0.isArchived }?.id
                    titleFocused = true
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
        .padding(.horizontal, FocusDesign.PanelSpace.horizontalEdge)
        .padding(.bottom, FocusDesign.PanelSpace.verticalEdge)
    }

    private func start() {
        guard !controller.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if controller.perform({ try controller.start(title: controller.draftTitle, categoryID: controller.draftCategoryID) }) {
            completion.clear()
        }
    }
    private func openWorkbench() {
        panelWindow.window?.orderOut(nil)
        dismiss()
        openWindow(id: "workbench")
        NSApp.activate(ignoringOtherApps: true)
    }
}
