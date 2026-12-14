/**
 * [INPUT]: 依赖 L10n、记录片段、统计日交集、NoteInput、备注基线校验动作与 CategoryLabel 的分类色点。
 * [OUTPUT]: 提供左右摘要与固定的“编辑”“删除”入口；片段和备注在下方滚动。
 *           摘要的分类名前带分类色点。
 * [POS]: 片段图按实际时间比例绘制，保留系统强调色；删除复用记录页确认动作。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct SessionDetail: View {
    @Bindable var controller: SessionController
    let session: SessionRecord
    let selectedDate: Date
    let onEdit: () -> Void
    let onDelete: () -> Void
    var onNotePresentationChange: (Bool) -> Void = { _ in }
    @ViewState private var showingNote = false
    private var zone: TimeZone { FocusPresentation.timeZone(for: controller.snapshot) }

    var body: some View {
        SessionTimeView(controller: controller) { now in content(now: now) }
            .sheet(isPresented: $showingNote, onDismiss: { onNotePresentationChange(false) }) {
                NoteEditor(controller: controller, session: session)
            }
    }

    private func content(now: Date) -> some View {
        VStack(spacing: 0) {
            summary(now: now)
                .padding(.horizontal, FocusDesign.Space.page)
                .padding(.top, FocusDesign.Space.page)
                .padding(.bottom, FocusDesign.Space.section)
            ScrollView {
                VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                            if session.segments.isEmpty {
                                Text(L10n.text("无已确认片段", "No confirmed intervals")).foregroundStyle(.secondary)
                            } else {
                                SegmentTimeline(session: session, now: now, zone: zone)
                            }
                            ForEach(session.segments.sorted { $0.startedAt < $1.startedAt }) { segment in
                                HStack(alignment: .firstTextBaseline) {
                                    VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                                        Text(segmentLabel(segment)).monospacedDigit().textSelection(.enabled)
                                        Text(FocusPresentation.dayLabel(segment.startedAt, timeZone: zone, format: "M月d日"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: FocusDesign.Space.control)
                                    Text(TimeMath.formatDuration(max(0, (segment.endedAt ?? now).timeIntervalSince(segment.startedAt))))
                                        .font(.callout).monospacedDigit().fixedSize()
                                }
                            }
                        }
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(L10n.text("专注片段", "Focus intervals"))
                            Spacer()
                            Text(L10n.text("\(session.segments.count) 段", "\(session.segments.count)")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    GroupBox {
                        Text(session.note.isEmpty ? L10n.text("无备注", "No note") : session.note)
                            .foregroundStyle(session.note.isEmpty ? .secondary : .primary)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(L10n.text("备注", "Note"))
                            Spacer(minLength: FocusDesign.Space.control)
                            Button(session.note.isEmpty ? L10n.text("添加", "Add") : L10n.text("编辑", "Edit")) {
                                onNotePresentationChange(true)
                                showingNote = true
                            }
                            .font(.callout).buttonStyle(.borderless)
                            .disabled(controller.isRecovering)
                            .accessibilityLabel(session.note.isEmpty ? L10n.text("添加备注", "Add note") : L10n.text("编辑备注", "Edit note"))
                            .accessibilityIdentifier("history.note")
                        }
                    }
                }
                .padding(.horizontal, FocusDesign.Space.page)
                .padding(.bottom, FocusDesign.Space.page)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func summary(now: Date) -> some View {
        let daily = TimeMath.contribution(of: session, on: selectedDate, boundary: DayBoundary(controller.snapshot), now: now)
        let full = TimeMath.duration(of: session, at: now)
        return FocusSurface {
            VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                HStack(alignment: .top, spacing: FocusDesign.Space.group) {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                        Text(session.title).font(FocusDesign.title).textSelection(.enabled)
                            .lineLimit(3).help(session.title)
                        CategoryLabel(metaLine, token: CategoryColor.token(for: session.categoryID, in: controller.snapshot))
                            .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: FocusDesign.Space.tight) {
                        Text(L10n.text("当天投入", "Focus this day")).font(.caption).foregroundStyle(.secondary)
                        Text(TimeMath.formatDuration(daily))
                            .font(.title2.weight(.semibold)).monospacedDigit().textSelection(.enabled)
                        if abs(full - daily) >= 1 {
                            Text(L10n.text("累计 \(TimeMath.formatDuration(full))", "Total \(TimeMath.formatDuration(full))"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.fixedSize(horizontal: true, vertical: false)
                }
                HStack(spacing: FocusDesign.Space.row) {
                    Spacer(minLength: 0)
                    let editLabel = session.status == .running
                        ? L10n.text("暂停并编辑记录", "Pause and edit session") : L10n.text("编辑记录", "Edit session")
                    Button(L10n.text("编辑", "Edit"), action: onEdit)
                        .help(editLabel)
                        .accessibilityLabel(editLabel)
                        .disabled(controller.isRecovering || showingNote)
                        .accessibilityIdentifier("history.edit")
                    Button(L10n.text("删除", "Delete"), role: .destructive, action: onDelete)
                        .accessibilityLabel(L10n.text("删除记录", "Delete session"))
                        .disabled(controller.isRecovering || session.status == .running || showingNote)
                        .accessibilityIdentifier("history.delete")
                }.font(.callout).buttonStyle(.borderless)
            }
        }
        .accessibilityIdentifier("history.summary")
    }

    /// 分类名排在首位，色点紧贴其前。
    private var metaLine: String {
        var parts = [FocusPresentation.categoryName(session.categoryID, in: controller.snapshot)]
        if session.status != .ended { parts.append(FocusPresentation.status(session.status)) }
        if session.isEdited { parts.append(L10n.text("已修正", "Edited")) }
        return parts.joined(separator: " · ")
    }

    private func segmentLabel(_ segment: SegmentRecord) -> String {
        let start = FocusPresentation.dayLabel(segment.startedAt, timeZone: zone, format: "HH:mm:ss")
        guard let end = segment.endedAt else { return L10n.text("\(start) — 计时中", "\(start) — Running") }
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
        }.help(L10n.text("空白区间未计时", "Gaps show untracked time"))
    }
}

struct NoteEditor: View {
    @Bindable var controller: SessionController
    let session: SessionRecord
    @Environment(\.dismiss) private var dismiss
    @ViewState private var note: String
    @ViewState private var baselineNote: String

    private var latestNote: String? { controller.snapshot.sessions.first { $0.id == session.id }?.note }

    init(controller: SessionController, session: SessionRecord) {
        self.controller = controller
        self.session = session
        _note = State(initialValue: session.note)
        _baselineNote = State(initialValue: session.note)
    }

    var body: some View {
        EditorSheet(title: L10n.text("编辑备注", "Edit note"), controller: controller) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                Text(session.title).foregroundStyle(.secondary).lineLimit(3)
                NoteInput(text: $note, identifier: "history.noteField",
                          height: FocusDesign.noteEditorHeight, initiallyFocused: true)
                if let latestNote, latestNote != baselineNote {
                    Text(L10n.text("备注已在其他位置修改。当前草稿尚未保存。", "This note changed elsewhere. Your draft hasn’t been saved."))
                        .font(.callout).foregroundStyle(.secondary)
                    Button(L10n.text("载入最新备注", "Load latest note")) {
                        note = latestNote
                        baselineNote = latestNote
                        controller.errorMessage = nil
                    }.accessibilityIdentifier("history.reloadNote")
                }
            }
        } actions: {
            Spacer()
            Button(L10n.text("取消", "Cancel"), role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(L10n.text("保存", "Save")) {
                if controller.perform({ try controller.updateNote(id: session.id, note: note, expectedNote: baselineNote) }) { dismiss() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(controller.isRecovering)
        }
    }
}
