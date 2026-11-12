/**
 * [INPUT]: 依赖 ReminderPrompt、StatusPanelState 草稿与 FocusDesign 间距。
 * [OUTPUT]: 显示提醒事实、关闭、稍后和明天第一件事编辑入口。
 * [POS]: 不复制原计时按钮；保存只发送标题，数据提交与错误由集成方负责。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct MenuReminderHeader: View {
    @Bindable var state: StatusPanelState
    let prompt: ReminderPrompt
    let action: (ReminderAction) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.row) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                    Text(prompt.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(prompt.detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: FocusDesign.Space.control)
                Button("关闭提醒", systemImage: "xmark") { action(.dismiss) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .accessibilityIdentifier("reminder.dismiss")
            }
            if state.isEditingNextFirstTask {
                TextField("明天第一件事", text: $state.nextFirstTaskTitle)
                    .textFieldStyle(.roundedBorder).focused($focused)
                    .accessibilityLabel("明天第一件事").accessibilityIdentifier("reminder.nextFirstTask")
                    .onSubmit(save)
                    .onAppear { focused = true }
                HStack {
                    Spacer()
                    Button("保存", action: save)
                        .disabled(state.nextFirstTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("reminder.saveNextFirstTask")
                }
            } else if prompt.actions.contains(.snooze) || prompt.actions.contains(.writeNextFirstTask) {
                HStack(spacing: FocusDesign.PanelSpace.row) {
                    if prompt.actions.contains(.snooze) {
                        Button("稍后") { action(.snooze) }.accessibilityIdentifier("reminder.snooze")
                    }
                    if prompt.actions.contains(.writeNextFirstTask) {
                        Button("明天第一件事") { action(.writeNextFirstTask) }
                            .accessibilityIdentifier("reminder.writeNextFirstTask")
                    }
                }
            }
        }
    }

    private func save() {
        let title = state.nextFirstTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        action(.saveNextFirstTask(title: title))
    }
}
