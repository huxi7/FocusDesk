/**
 * [INPUT]: 依赖 L10n、统计日裁切片段、记录快照、DayBoundary、记录动作与 CategoryLabel 的分类色点。
 * [OUTPUT]: 展示所选统计日的到达事实、累计、片段行与原记录选择入口；每行的分类名前带分类色点。
 * [POS]: 记录详情的时间索引；内容边距与滚动条边距独立，滚动条沿分栏外缘。
 *        色点沿正文左缘排成一列，分类名紧随其后。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewDayTimeline: View {
    let snapshot: WorkspaceSnapshot
    let date: Date
    let filter: ReviewFilter
    let now: Date
    let selectedSessionID: UUID?
    let isRecovering: Bool
    let select: (UUID) -> Void
    let edit: (SessionRecord) -> Void
    let delete: (SessionRecord) -> Void
    @ViewState private var locallySelectedSessionID: UUID?

    private var zone: TimeZone { FocusPresentation.timeZone(for: snapshot) }
    private var boundary: DayBoundary { DayBoundary(snapshot) }
    private var spans: [ReviewFocusSpan] {
        ReviewInsights.spans(snapshot: snapshot, on: date, filter: filter, now: now)
    }
    private var unsegmented: [SessionRecord] {
        let day = boundary.interval(containing: date)
        return snapshot.sessions.filter {
            $0.segments.isEmpty && filter.includes($0.categoryID) && day.start <= $0.createdAt && $0.createdAt < day.end
        }.sorted { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        let daySpans = spans
        let sessionsByID = Dictionary(uniqueKeysWithValues: snapshot.sessions.map { ($0.id, $0) })
        let total = daySpans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.text("当日投入", "Focus this day")).font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(TimeMath.formatDuration(total)).font(.headline).monospacedDigit()
            }
            .padding(.horizontal, FocusDesign.Space.page).padding(.vertical, FocusDesign.Space.row)
            if let arrival = snapshot.arrivals.first(where: { $0.day == boundary.day(containing: date) }) {
                let time = FocusPresentation.dayLabel(arrival.arrivedAt, timeZone: zone, format: "HH:mm")
                Text(L10n.text("到达 \(time)", "Arrived at \(time)"))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .padding(.horizontal, FocusDesign.Space.page).padding(.bottom, FocusDesign.Space.row)
                    .accessibilityIdentifier("history.arrival")
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                        if daySpans.isEmpty && unsegmented.isEmpty {
                            empty
                        } else {
                            ForEach(daySpans) { span in
                                if let session = sessionsByID[span.sessionID] {
                                    timelineRow(span, session: session)
                                        .id(span.id)
                                }
                            }
                            if !unsegmented.isEmpty {
                                Text(L10n.text("无已确认片段", "No confirmed intervals")).font(.caption).foregroundStyle(.secondary)
                                    .padding(.top, FocusDesign.Space.row).padding(.horizontal, FocusDesign.Space.row)
                                ForEach(unsegmented) { session in
                                    Button { locallySelectedSessionID = session.id; select(session.id) } label: {
                                        HStack(alignment: .firstTextBaseline) {
                                            VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                                                Text(session.title).lineLimit(2)
                                                CategoryLabel(categoryID: session.categoryID, in: snapshot)
                                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                            }
                                            Spacer()
                                            Text(FocusPresentation.status(session.status)).foregroundStyle(.secondary)
                                        }.padding(FocusDesign.Space.row).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu { actions(session) }
                                    .id(session.id)
                                    .accessibilityIdentifier("history.record.\(session.id.uuidString)")
                                }
                            }

                        }
                    }
                }
                .contentMargins(.horizontal, FocusDesign.Space.group, for: .scrollContent)
                .contentMargins(.vertical, FocusDesign.Space.control, for: .scrollContent)
                .contentMargins(.trailing, 0, for: .scrollIndicators)
                .onAppear { scrollToSelection(proxy, spans: daySpans) }
                .onChange(of: selectedSessionID) { _, id in
                    if id != locallySelectedSessionID { scrollToSelection(proxy, spans: daySpans) }
                    locallySelectedSessionID = nil
                }
            }
        }
        .accessibilityIdentifier("history.timeline")
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            Text(filter == .all ? L10n.text("当天暂无记录", "No records for this day") : L10n.text("当前分类下暂无记录", "No records in this category"))
                .font(.headline)
            if filter != .all {
                Text(L10n.text("时间轴仅显示当前分类。", "The timeline is filtered by category."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.padding(FocusDesign.Space.row)
    }

    private func timelineRow(_ span: ReviewFocusSpan, session: SessionRecord) -> some View {
        let selected = selectedSessionID == span.sessionID
        return Button { locallySelectedSessionID = span.sessionID; select(span.sessionID) } label: {
            HStack(alignment: .top, spacing: FocusDesign.Space.row) {
                VStack(alignment: .trailing, spacing: FocusDesign.Space.tight) {
                    Text(time(span.start)).font(.caption).foregroundStyle(.secondary)
                    Text(time(span.end)).font(.caption).foregroundStyle(.secondary)
                }.monospacedDigit().frame(width: 36, alignment: .trailing)
                VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                    Text(span.title).font(.body.weight(.medium)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.control) {
                        CategoryLabel(categoryID: span.categoryID, in: snapshot)
                            .lineLimit(2).help(FocusPresentation.categoryName(span.categoryID, in: snapshot))
                        Spacer(minLength: 4)
                        Text(TimeMath.formatDuration(span.end.timeIntervalSince(span.start)))
                            .monospacedDigit().fixedSize()
                    }.font(.caption).foregroundStyle(.secondary)
                    if session.status == .running && session.segments.contains(where: { $0.id == span.id.segment && $0.endedAt == nil }) {
                        Text(L10n.text("正在专注", "Focusing")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(FocusDesign.Space.control)
            .background(selected ? Color.primary.opacity(0.065) : Color.clear,
                        in: RoundedRectangle(cornerRadius: FocusDesign.cornerRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { actions(session) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(L10n.text("查看原记录的全部片段与备注", "View all intervals and notes for this session"))
        .accessibilityIdentifier("history.record.\(session.id.uuidString)")
    }

    @ViewBuilder private func actions(_ session: SessionRecord) -> some View {
        Button(session.status == .running ? L10n.text("暂停并编辑…", "Pause and edit…") : L10n.text("编辑记录…", "Edit session…")) { edit(session) }
            .disabled(isRecovering)
        Button(L10n.text("删除记录", "Delete session"), role: .destructive) { delete(session) }
            .disabled(isRecovering || session.status == .running)
    }

    /// 起止按真实钟点显示；只有截止于午夜日界的片段显示 24:00。
    private func time(_ value: Date) -> String {
        if boundary.startHour == 0, value == boundary.interval(containing: date).end { return "24:00" }
        return FocusPresentation.dayLabel(value, timeZone: zone, format: "HH:mm")
    }

    private func scrollToSelection(_ proxy: ScrollViewProxy, spans: [ReviewFocusSpan]) {
        guard let id = selectedSessionID else { return }
        if let span = spans.first(where: { $0.sessionID == id }) { proxy.scrollTo(span.id, anchor: .center) }
        else { proxy.scrollTo(id, anchor: .center) }
    }
}
