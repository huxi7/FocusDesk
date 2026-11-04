/**
 * [INPUT]: 依赖已结束记录、备注基线校验、FocusDesign 与 Observation。
 * [OUTPUT]: 提供结束反馈、备注草稿、冲突反馈与明确重新载入。
 * [POS]: 草稿与载入基线分离；冲突或写盘失败保留输入。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI
import Observation

@Observable @MainActor
final class SessionCompletion {
    private(set) var sessionID: UUID?
    private(set) var title = ""
    private(set) var isEditing = false
    private var baselineNote = ""
    var note = ""

    func show(_ session: SessionRecord) {
        sessionID = session.id
        title = session.title
        note = session.note
        baselineNote = session.note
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
        baselineNote = ""
        isEditing = false
    }

    func hasConflict(using controller: SessionController) -> Bool {
        guard let session = controller.snapshot.sessions.first(where: { $0.id == sessionID }) else { return false }
        return session.note != baselineNote
    }

    func reload(using controller: SessionController) {
        guard let sessionID else { return }
        _ = controller.perform {
            guard let session = controller.snapshot.sessions.first(where: { $0.id == sessionID }) else {
                throw FocusDeskError.invalid("记录已不存在。")
            }
            title = session.title
            note = session.note
            baselineNote = session.note
        }
    }

    func save(using controller: SessionController) {
        guard let sessionID else { return }
        if controller.perform({ try controller.updateNote(id: sessionID, note: note, expectedNote: baselineNote) }) { clear() }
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
            if completion.hasConflict(using: controller) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                    Text("备注已在其他位置更新，当前草稿已保留。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("重新载入最新备注") {
                        completion.reload(using: controller)
                        focused = true
                    }
                    .buttonStyle(.borderless).font(.callout)
                    .help("用最新备注替换当前草稿")
                    .accessibilityIdentifier("completion.reloadNote")
                }
            }
            HStack(spacing: 12) {
                Spacer()
                Button("取消") { completion.clear() }
                    .buttonStyle(.glass).keyboardShortcut(.cancelAction)
                Button("保存备注") { completion.save(using: controller) }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("completion.save")
            }.buttonBorderShape(.capsule)
        }
        .onAppear { focused = true }
    }
}
