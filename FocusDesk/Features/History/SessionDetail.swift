/**
 * [INPUT]: 依赖 FocusDesign、记录片段、日交集与备注动作。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供灰底事实分组、片段时间轴与备注编辑。
 * [POS]: 只显示事实字段；跨日时补充完整累计。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct SessionDetail: View {
    @Bindable var controller: SessionController
    let session: SessionRecord
    let selectedDate: Date
    let onEdit: () -> Void
    let onDelete: () -> Void
    @ViewState private var showingNote = false
    private var zone: TimeZone { FocusPresentation.timeZone(for: controller.snapshot) }

    var body: some View {
        SessionTimeView(controller: controller) { now in content(now: now) }
            .sheet(isPresented: $showingNote) { NoteEditor(controller: controller, session: session) }
    }

    private func content(now: Date) -> some View {
        let daily = TimeMath.contribution(of: session, on: selectedDate, timeZone: zone, now: now)
        let full = TimeMath.duration(of: session, at: now)
        return ScrollView {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                FocusSurface {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        Text(session.title).font(.headline).textSelection(.enabled)
                        LabeledContent("分类", value: FocusPresentation.categoryName(session.categoryID, in: controller.snapshot))
                        LabeledContent("状态", value: FocusPresentation.status(session.status))
                        LabeledContent("当天专注") {
                            Text(FocusPresentation.shortDuration(daily)).monospacedDigit()
                        }
                        if abs(full - daily) >= 1 {
                            LabeledContent("完整累计") { Text(FocusPresentation.shortDuration(full)).monospacedDigit() }
                        }
                    }
                }
                GroupBox("备注") {
                    HStack {
                        Text(session.note.isEmpty ? "无备注" : session.note)
                            .foregroundStyle(session.note.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        Button(session.note.isEmpty ? "添加…" : "编辑…") { showingNote = true }
                            .disabled(controller.isRecovering).accessibilityIdentifier("history.note")
                    }
                }
                GroupBox("专注片段") {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        if !session.segments.isEmpty { SegmentTimeline(session: session, now: now, zone: zone).padding(.vertical, FocusDesign.Space.control) }
                        ForEach(session.segments.sorted { $0.startedAt < $1.startedAt }) { segment in
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                                    Text(segmentLabel(segment, now: now)).monospacedDigit().textSelection(.enabled)
                                    Text(FocusPresentation.dayLabel(segment.startedAt, timeZone: zone, format: "M月d日"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(TimeMath.formatDuration(max(0, (segment.endedAt ?? now).timeIntervalSince(segment.startedAt))))
                                    .monospacedDigit().fixedSize()
                            }
                        }
                        if session.segments.isEmpty { Text("无已确认片段").foregroundStyle(.secondary) }
                        HStack {
                            Text("\(session.segments.count) 段").foregroundStyle(.secondary)
                            Spacer()
                            Button(session.status == .running ? "暂停并编辑…" : "编辑记录…", action: onEdit)
                                .disabled(controller.isRecovering).accessibilityIdentifier("history.edit")
                        }
                    }
                }
                HStack {
                    Text(session.source == .manual ? "手动补记" : "计时记录").foregroundStyle(.secondary)
                    if session.isEdited { Text("已修正").foregroundStyle(.secondary) }
                    Spacer()
                    Button("删除记录", role: .destructive, action: onDelete)
                        .disabled(controller.isRecovering || session.status == .running).accessibilityIdentifier("history.delete")
                }
            }.padding(FocusDesign.Space.group)
        }
    }

    private func segmentLabel(_ segment: SegmentRecord, now: Date) -> String {
        let start = FocusPresentation.dayLabel(segment.startedAt, timeZone: zone, format: "HH:mm:ss")
        guard let end = segment.endedAt else { return "\(start) — 计时中" }
        let format = TimeMath.calendar(timeZone: zone).isDate(segment.startedAt, inSameDayAs: end) ? "HH:mm:ss" : "M/d HH:mm:ss"
        return "\(start) — \(FocusPresentation.dayLabel(end, timeZone: zone, format: format))"
    }
}

private struct SegmentTimeline: View {
    let session: SessionRecord
    let now: Date
    let zone: TimeZone
    var body: some View {
        let first = session.segments.map(\.startedAt).min() ?? now
        let last = session.segments.map { $0.endedAt ?? now }.max() ?? now
        let span = max(1, last.timeIntervalSince(first))
        VStack(spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1)
                    ForEach(session.segments) { segment in
                        RoundedRectangle(cornerRadius: 2).fill(Color.accentColor)
                            .frame(width: max(2, geometry.size.width * max(0, (segment.endedAt ?? now).timeIntervalSince(segment.startedAt)) / span), height: 6)
                            .offset(x: geometry.size.width * segment.startedAt.timeIntervalSince(first) / span)
                    }
                }.frame(height: 6)
            }.frame(height: 6).clipped().accessibilityHidden(true)
            HStack {
                Text(FocusPresentation.dayLabel(first, timeZone: zone, format: "M/d HH:mm"))
                Spacer()
                Text(FocusPresentation.dayLabel(last, timeZone: zone, format: "M/d HH:mm"))
            }.font(.caption2).foregroundStyle(.secondary)
        }.help("空白区间未计时")
    }
}

struct NoteEditor: View {
    @Bindable var controller: SessionController
    let session: SessionRecord
    @Environment(\.dismiss) private var dismiss
    @ViewState private var note: String

    init(controller: SessionController, session: SessionRecord) {
        self.controller = controller
        self.session = session
        _note = State(initialValue: session.note)
    }

    @FocusState private var focused: Bool

    var body: some View {
        EditorSheet(title: "编辑备注", controller: controller, width: 480) {
            VStack(alignment: .leading, spacing: 10) {
                Text(session.title).foregroundStyle(.secondary).lineLimit(3)
                TextEditor(text: $note)
                    .font(.body)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, lineWidth: 0.5))
                    .frame(height: 160)
                    .focused($focused)
                    .accessibilityLabel("备注")
                    .accessibilityIdentifier("history.noteField")
            }
        } actions: {
            Spacer()
            Button("取消", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("保存") {
                if controller.perform({ try controller.updateNote(id: session.id, note: note) }) { dismiss() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(controller.isRecovering)
        }
        .onAppear { focused = true }
    }
}
