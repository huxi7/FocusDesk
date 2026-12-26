/**
 * [INPUT]: 依赖 L10n 的中英文文案、浮窗间距、计时状态、显示时钟、动作成功回调、CategoryLabel 与 CategoryPicker。
 * [OUTPUT]: 提供原计时按钮、计时中名称与分类编辑及 MenuSessionActions。
 * [POS]: 名称与分类原地编辑。单字段提交核对编辑前的值，保留计时片段。
 *        暂停与继续共用 Command-Shift-P；动作回报不要求集成方再次提交。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CurrentSessionPanel: View {
    @Bindable var controller: SessionController
    var onEnd: (SessionRecord) -> Void
    var onReminderAction: (ReminderAction) -> Void = { _ in }
    @ViewState private var titleBaseline: (id: UUID, title: String)?
    @ViewState private var titleDraft = ""
    @FocusState private var titleFocused: Bool
    @ViewState private var titleHover = false
    @ViewState private var categoryHover = false

    var body: some View {
        SessionTimeView(controller: controller) { now in
            if let session = controller.currentSession {
                VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.row) {
                    titleRow(session)
                    HStack {
                        categoryRow(session)
                        Spacer()
                        Text(FocusPresentation.status(session.status))
                    }.font(.caption).foregroundStyle(.secondary)
                    Text(TimeMath.clockDuration(TimeMath.duration(of: session, at: now)))
                        .font(.system(size: 40, weight: .regular, design: .rounded).monospacedDigit())
                        .contentTransition(.identity).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityLabel(L10n.text("本次累计专注", "Session focus time"))
                        .accessibilityValue(TimeMath.formatDuration(TimeMath.duration(of: session, at: now)))
                        .accessibilityIdentifier("session.duration")
                    HStack(spacing: 20) {
                        if session.status == .running {
                            Button {
                                _ = controller.perform { try controller.pause() }
                            } label: {
                                Label(L10n.text("暂停", "Pause"), systemImage: "pause.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .keyboardShortcut("p", modifiers: [.command, .shift])
                            .help(L10n.text("暂停专注（Command-Shift-P）", "Pause session (Command-Shift-P)"))
                            .accessibilityIdentifier("session.pause")
                        } else {
                            Button {
                                MenuSessionActions.resume(controller, onSuccess: onReminderAction)
                            } label: {
                                Label(L10n.text("继续", "Resume"), systemImage: "play.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .keyboardShortcut("p", modifiers: [.command, .shift])
                            .help(L10n.text("继续专注（Command-Shift-P）", "Resume session (Command-Shift-P)"))
                            .accessibilityIdentifier("session.resume")
                        }
                        Button(L10n.text("结束专注", "End session"), systemImage: "stop.fill") {
                            MenuSessionActions.end(controller, onEnd: onEnd, onSuccess: onReminderAction)
                        }
                        .buttonStyle(.glass).fixedSize()
                        .help(L10n.text("结束专注", "End session")).accessibilityIdentifier("session.end")
                    }
                    .controlSize(.large)
                    .buttonBorderShape(.capsule)
                }
            }
        }
        .onChange(of: controller.currentSession?.id) { _, _ in titleBaseline = nil }
        .onChange(of: controller.workspace.replacementID) { _, _ in titleBaseline = nil }
    }

    @ViewBuilder
    private func titleRow(_ session: SessionRecord) -> some View {
        if titleBaseline?.id == session.id {
            HStack(spacing: FocusDesign.Space.control) {
                TextField(L10n.text("事项名称", "Task name"), text: $titleDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
                    .focused($titleFocused)
                    .onAppear { titleFocused = true }
                    .onSubmit(saveTitle)
                    .onExitCommand { titleBaseline = nil }
                    .accessibilityIdentifier("session.titleEditor")
                Button(L10n.text("保存", "Save"), systemImage: "checkmark", action: saveTitle)
                    .help(L10n.text("保存事项名称", "Save task name"))
                Button(L10n.text("取消", "Cancel"), systemImage: "xmark") { titleBaseline = nil }
                    .help(L10n.text("取消编辑", "Cancel editing"))
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
        } else {
            Button {
                titleDraft = session.title
                titleBaseline = (session.id, session.title)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.control) {
                    Text(session.title)
                        .font(.system(size: 16, weight: .semibold)).lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "pencil").foregroundStyle(.secondary)
                        .opacity(titleHover ? 1 : 0).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { titleHover = $0 }
            .help(L10n.text("编辑事项名称", "Edit task name"))
            .accessibilityIdentifier("session.editTitle")
        }
    }

    private func categoryRow(_ session: SessionRecord) -> some View {
        Menu {
            CategoryPicker(selection: Binding(get: { session.categoryID }, set: { value in
                _ = controller.perform {
                    try controller.updateCurrentCategory(id: session.id, categoryID: value,
                                                         expectedCategoryID: session.categoryID)
                }
            }), categories: controller.snapshot.categories, inline: true)
        } label: {
            HStack(spacing: FocusDesign.Space.tight) {
                CategoryLabel(categoryID: session.categoryID, in: controller.snapshot).lineLimit(1)
                Image(systemName: "chevron.down")
                    .opacity(categoryHover ? 1 : 0).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .onHover { categoryHover = $0 }
        .help(L10n.text("修改整条记录的分类", "Change category for the entire session"))
        .accessibilityIdentifier("session.editCategory")
    }

    private func saveTitle() {
        guard let original = titleBaseline else { return }
        if controller.perform({
            try controller.updateCurrentTitle(id: original.id, title: titleDraft, expectedTitle: original.title)
        }) {
            titleBaseline = nil
        }
    }
}

/// 原按钮与测试共用保存边界；失败只更新控制器错误，不发送动作。
@MainActor
enum MenuSessionActions {
    @discardableResult
    static func start(_ controller: SessionController, onSuccess: (ReminderAction) -> Void) -> Bool {
        guard controller.perform({ try controller.start(title: controller.draftTitle, categoryID: controller.draftCategoryID) }),
              let session = controller.currentSession else { return false }
        onSuccess(.start(title: session.title))
        return true
    }

    static func resume(_ controller: SessionController, onSuccess: (ReminderAction) -> Void) {
        if controller.perform({ try controller.resume() }) { onSuccess(.resume) }
    }

    static func end(_ controller: SessionController, onEnd: (SessionRecord) -> Void,
                    onSuccess: (ReminderAction) -> Void) {
        guard let session = controller.currentSession else { return }
        if controller.perform({ try controller.end() }) {
            onEnd(session)
            onSuccess(.end)
        }
    }
}
