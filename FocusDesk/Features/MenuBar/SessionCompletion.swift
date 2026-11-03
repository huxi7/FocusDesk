/**
 * [INPUT]: 依赖已结束记录、控制器备注提交和 Observation。
 * [OUTPUT]: 提供短时结束反馈状态与浮窗内备注表单。
 * [POS]: 浮窗独占临时草稿；过期只收起提示，编辑或保存失败保留输入。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI
import Observation

@Observable @MainActor
final class SessionCompletion {
    private(set) var sessionID: UUID?
    private(set) var title = ""
    private(set) var isEditing = false
    var note = ""

    func show(_ session: SessionRecord) {
        sessionID = session.id
        title = session.title
        note = session.note
        isEditing = false
    }

    func beginEditing() {
        guard sessionID != nil else { return }
        isEditing = true
    }

    func expire() {
        if !isEditing { clear() }
    }

    func clear() {
        sessionID = nil
        title = ""
        note = ""
        isEditing = false
    }

    func save(using controller: SessionController) {
        guard let sessionID else { return }
        if controller.perform({ try controller.updateNote(id: sessionID, note: note) }) { clear() }
    }
}

struct CompletionNoteEditor: View {
    let controller: SessionController
    @Bindable var completion: SessionCompletion
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("专注备注").font(.headline)
                Text(completion.title).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            TextField("记下进展，或下次从哪里继续", text: $completion.note, axis: .vertical)
                .lineLimit(3...5).textFieldStyle(.roundedBorder)
                .focused($focused).accessibilityIdentifier("completion.note")
                .accessibilityLabel("专注备注")
            HStack(spacing: 12) {
                Spacer()
                Button("取消") { completion.clear() }.keyboardShortcut(.cancelAction)
                Button("保存备注") { completion.save(using: controller) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("completion.save")
            }.buttonStyle(.bordered)
        }
        .onAppear { focused = true }
    }
}
