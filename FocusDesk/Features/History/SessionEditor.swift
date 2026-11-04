/**
 * [INPUT]: 依赖 SessionDraft、CategoryPicker、NoteInput 与 TimeRangeFields。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 名称与分类以系统细线分隔；新增片段自动滚入视口。
 * [POS]: 窗口保存本地草稿；提交成功前不改存储事实。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct SessionEditorTarget: Identifiable {
    let id = UUID()
    var sessionID: UUID?
    var draft: SessionDraft

    init(session: SessionRecord) {
        sessionID = session.id
        draft = SessionDraft(title: session.title, categoryID: session.categoryID, note: session.note,
                             ranges: session.segments.compactMap { segment in
            guard let end = segment.endedAt else { return nil }
            return TimeRange(id: segment.id, start: segment.startedAt, end: end)
        }.sorted { $0.start < $1.start })
    }

    private init(draft: SessionDraft) {
        sessionID = nil
        self.draft = draft
    }

    static func manual(on date: Date, now: Date, timeZone: TimeZone) -> Self {
        Self(draft: SessionDraft(title: "", categoryID: nil,
                                ranges: [FocusPresentation.initialRange(on: date, now: now, timeZone: timeZone)]))
    }
}

struct SessionEditor: View {
    @Bindable var controller: SessionController
    let target: SessionEditorTarget
    @Environment(\.dismiss) private var dismiss
    @ViewState private var title: String
    @ViewState private var categoryID: UUID?
    @ViewState private var note: String
    @ViewState private var ranges: [TimeRange]
    @ViewState private var addedRangeID: UUID?

    init(controller: SessionController, target: SessionEditorTarget) {
        self.controller = controller
        self.target = target
        _title = State(initialValue: target.draft.title)
        _categoryID = State(initialValue: target.draft.categoryID)
        _note = State(initialValue: target.draft.note)
        _ranges = State(initialValue: target.draft.ranges)
    }

    var body: some View {
        ScrollViewReader { proxy in
            EditorSheet(title: target.sessionID == nil ? "补记专注" : "编辑记录", controller: controller, width: FocusDesign.recordEditorWidth) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                    FocusSurface {
                        SessionIdentityFields(title: $title, categoryID: $categoryID,
                                              categories: controller.snapshot.categories,
                                              initiallyFocused: true, titleIdentifier: "editor.title")
                    }
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("专注片段").font(FocusDesign.sectionTitle)
                            Spacer()
                            Text("合计 \(TimeMath.formatDuration(ranges.reduce(0) { $0 + max(0, $1.end.timeIntervalSince($1.start)) }))")
                                .font(FocusDesign.detail).monospacedDigit().foregroundStyle(.secondary)
                        }
                        TimeRangeFields(ranges: $ranges, timeZone: FocusPresentation.timeZone(for: controller.snapshot))
                    }
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        Text("备注").font(FocusDesign.sectionTitle)
                        NoteInput(text: $note, identifier: "editor.note")
                    }
                }
                .onChange(of: addedRangeID) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .bottom) }
                }
            } actions: {
                Button("添加片段", systemImage: "plus", action: addRange)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("editor.addRange")
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存记录", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ranges.isEmpty || controller.isRecovering)
                    .accessibilityIdentifier("editor.save")
            }
        }
    }

    private func addRange() {
        let ordered = ranges.sorted { $0.start < $1.start }
        let newRange: TimeRange
        if let last = ordered.last, last.end < controller.now.addingTimeInterval(-60) {
            newRange = TimeRange(start: last.end, end: min(last.end.addingTimeInterval(1_800), controller.now))
        } else if let first = ordered.first {
            newRange = TimeRange(start: first.start.addingTimeInterval(-1_800), end: first.start)
        } else {
            newRange = FocusPresentation.initialRange(on: controller.now, now: controller.now, timeZone: FocusPresentation.timeZone(for: controller.snapshot))
        }
        ranges.append(newRange)
        addedRangeID = newRange.id
        ranges.sort { $0.start < $1.start }
    }

    private func save() {
        let draft = SessionDraft(title: title, categoryID: categoryID, note: note, ranges: ranges)
        if controller.perform({ try controller.saveSession(id: target.sessionID, draft: draft) }) { dismiss() }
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
            EditorTextField(title: "事项", prompt: "输入事项名称", text: $title,
                            identifier: titleIdentifier, initiallyFocused: initiallyFocused)
            Divider()
            EditorRow("分类") {
                ViewThatFits(in: .horizontal) {
                    CategoryPicker(selection: $categoryID, categories: categories).fixedSize()
                    CategoryPicker(selection: $categoryID, categories: categories)
                }
            }
        }
    }
}
