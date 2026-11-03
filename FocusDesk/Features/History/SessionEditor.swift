/**
 * [INPUT]: 依赖 SessionDraft、EditorSheet 与 TimeRangeFields。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供事项优先、时间并列和可展开备注的记录草稿。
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
    @ViewState private var showingNote: Bool
    @FocusState private var titleFocused: Bool

    init(controller: SessionController, target: SessionEditorTarget) {
        self.controller = controller
        self.target = target
        _title = State(initialValue: target.draft.title)
        _categoryID = State(initialValue: target.draft.categoryID)
        _note = State(initialValue: target.draft.note)
        _ranges = State(initialValue: target.draft.ranges)
        _showingNote = State(initialValue: !target.draft.note.isEmpty)
    }

    var body: some View {
        EditorSheet(title: target.sessionID == nil ? "补记专注" : "编辑记录", controller: controller, width: 560) {
            VStack(alignment: .leading, spacing: 18) {
                EditorField("事项") {
                    TextField("这段时间做了什么？", text: $title)
                        .focused($titleFocused).controlSize(.large)
                        .accessibilityLabel("事项")
                        .accessibilityIdentifier("editor.title")
                }
                CategoryPicker(selection: $categoryID, categories: controller.snapshot.categories)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("专注时间").font(.callout.weight(.medium))
                        Text("合计 \(TimeMath.formatDuration(ranges.reduce(0) { $0 + max(0, $1.end.timeIntervalSince($1.start)) }))")
                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button("添加片段", systemImage: "plus", action: addRange)
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("editor.addRange")
                    }
                    ScrollView {
                        TimeRangeFields(ranges: $ranges, timeZone: FocusPresentation.timeZone(for: controller.snapshot))
                            .padding(4)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(controller.errorMessage == nil ? 156 : 124, CGFloat(max(1, ranges.count)) * 96))
                }
                DisclosureGroup("备注（可选）", isExpanded: $showingNote) {
                    TextField("记下进展或后续安排", text: $note, axis: .vertical)
                        .lineLimit(2...3).padding(.top, 8)
                        .accessibilityLabel("进展备注")
                }.font(.callout).foregroundStyle(.secondary)
            }
        } actions: {
            Spacer()
            Button("取消", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("保存记录", action: save)
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ranges.isEmpty || controller.isRecovering)
                .accessibilityIdentifier("editor.save")
        }
        .onAppear { titleFocused = true }
    }

    private func addRange() {
        let ordered = ranges.sorted { $0.start < $1.start }
        if let last = ordered.last, last.end < controller.now.addingTimeInterval(-60) {
            ranges.append(TimeRange(start: last.end, end: min(last.end.addingTimeInterval(1_800), controller.now)))
        } else if let first = ordered.first {
            ranges.append(TimeRange(start: first.start.addingTimeInterval(-1_800), end: first.start))
        } else {
            ranges.append(FocusPresentation.initialRange(on: controller.now, now: controller.now, timeZone: FocusPresentation.timeZone(for: controller.snapshot)))
        }
        ranges.sort { $0.start < $1.start }
    }

    private func save() {
        let draft = SessionDraft(title: title, categoryID: categoryID, note: note, ranges: ranges)
        if controller.perform({ try controller.saveSession(id: target.sessionID, draft: draft) }) { dismiss() }
    }
}
