/**
 * [INPUT]: 依赖 L10n、SessionRecord 基线、SessionDraft、CategoryPicker、NoteInput 与 TimeRangeFields。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供补记、整条记录编辑与冲突后的显式重载。
 * [POS]: 编辑器持有打开时的记录与可变草稿。提交时控制器再次核对基线。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct SessionEditorTarget: Identifiable {
    let id = UUID()
    let expected: SessionRecord?
    var draft: SessionDraft

    init(session: SessionRecord) {
        expected = session
        draft = SessionDraft(title: session.title, categoryID: session.categoryID, note: session.note,
                             ranges: session.segments.compactMap { segment in
            guard let end = segment.endedAt else { return nil }
            return TimeRange(id: segment.id, start: segment.startedAt, end: end)
        }.sorted { $0.start < $1.start })
    }

    private init(draft: SessionDraft) {
        expected = nil
        self.draft = draft
    }

    static func manual(on date: Date, now: Date, boundary: DayBoundary) -> Self {
        Self(draft: SessionDraft(title: "", categoryID: nil,
                                ranges: [FocusPresentation.initialRange(on: date, now: now, boundary: boundary)]))
    }

    func latest(in snapshot: WorkspaceSnapshot) -> SessionRecord? {
        guard let expected else { return nil }
        return snapshot.sessions.first { $0.id == expected.id }
    }
}

struct SessionEditor: View {
    @Bindable var controller: SessionController
    @Environment(\.dismiss) private var dismiss
    @ViewState private var editor: SessionEditorTarget
    @ViewState private var addedRangeID: UUID?

    init(controller: SessionController, target: SessionEditorTarget) {
        self.controller = controller
        _editor = ViewState(initialValue: target)
    }

    var body: some View {
        let latest = editor.latest(in: controller.snapshot)
        let conflict = latest != editor.expected
        return ScrollViewReader { proxy in
            EditorSheet(title: editor.expected == nil ? L10n.text("补记专注", "Add session") : L10n.text("编辑记录", "Edit session"), controller: controller, width: FocusDesign.recordEditorWidth) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                    FocusSurface {
                        SessionIdentityFields(title: $editor.draft.title, categoryID: $editor.draft.categoryID,
                                              categories: controller.snapshot.categories,
                                              initiallyFocused: true, titleIdentifier: "editor.title")
                    }
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(L10n.text("专注片段", "Focus intervals")).font(FocusDesign.sectionTitle)
                            Spacer()
                            let total = TimeMath.formatDuration(editor.draft.ranges.reduce(0) { $0 + max(0, $1.end.timeIntervalSince($1.start)) })
                            Text(L10n.text("合计 \(total)", "Total \(total)"))
                                .font(FocusDesign.detail).monospacedDigit().foregroundStyle(.secondary)
                        }
                        TimeRangeFields(ranges: $editor.draft.ranges, timeZone: FocusPresentation.timeZone(for: controller.snapshot))
                    }
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        Text(L10n.text("备注", "Note")).font(FocusDesign.sectionTitle)
                        NoteInput(text: $editor.draft.note, identifier: "editor.note")
                    }
                }
                .onChange(of: addedRangeID) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .bottom) }
                }
            } actions: {
                if conflict {
                    conflictNotice(latest)
                } else {
                    Button(L10n.text("添加片段", "Add interval"), systemImage: "plus", action: addRange)
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("editor.addRange")
                }
                Spacer()
                Button(L10n.text("取消", "Cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if !conflict {
                    Button(L10n.text("保存记录", "Save session"), action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(editor.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || editor.draft.ranges.isEmpty || controller.isRecovering)
                        .accessibilityIdentifier("editor.save")
                }
            }
        }
    }

    private func conflictNotice(_ latest: SessionRecord?) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
            if let latest {
                if latest.status == .running {
                    Text(L10n.text("这条记录正在计时。暂停后可载入最新记录。", "This session is running. Pause it to reload the latest version."))
                } else {
                    Text(L10n.text("记录已更新，当前草稿已保留。", "The session changed. Your draft is still here."))
                    Button(L10n.text("放弃草稿并载入最新记录", "Discard draft and reload")) {
                        editor = SessionEditorTarget(session: latest)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("editor.reload")
                }
            } else {
                Text(L10n.text("记录已删除，当前草稿已保留。", "The session was deleted. Your draft is still here."))
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("editor.conflict")
    }

    private func addRange() {
        let ordered = editor.draft.ranges.sorted { $0.start < $1.start }
        let newRange: TimeRange
        if let last = ordered.last, last.end < controller.now.addingTimeInterval(-60) {
            newRange = TimeRange(start: last.end, end: min(last.end.addingTimeInterval(1_800), controller.now))
        } else if let first = ordered.first {
            newRange = TimeRange(start: first.start.addingTimeInterval(-1_800), end: first.start)
        } else {
            newRange = FocusPresentation.initialRange(on: controller.now, now: controller.now, boundary: DayBoundary(controller.snapshot))
        }
        editor.draft.ranges.append(newRange)
        addedRangeID = newRange.id
        editor.draft.ranges.sort { $0.start < $1.start }
    }

    private func save() {
        if controller.perform({ try controller.saveSession(expected: editor.expected, draft: editor.draft) }) { dismiss() }
    }
}

// MARK: - 记录与开发预览共用的两列表单

struct SessionIdentityFields: View {
    @Binding var title: String
    @Binding var categoryID: UUID?
    let categories: [CategoryRecord]
    let initiallyFocused: Bool
    let titleIdentifier: String
    var body: some View {
        VStack(spacing: FocusDesign.Space.control) {
            EditorTextField(title: L10n.text("事项", "Task"), prompt: L10n.text("输入事项名称", "Enter a task name"), text: $title,
                            identifier: titleIdentifier, initiallyFocused: initiallyFocused)
            Divider()
            EditorRow(L10n.text("分类", "Category")) {
                ViewThatFits(in: .horizontal) {
                    CategoryPicker(selection: $categoryID, categories: categories).fixedSize()
                    CategoryPicker(selection: $categoryID, categories: categories)
                }
            }
        }
    }
}
