/**
 * [INPUT]: 依赖 L10n、Clipboard、工作台导航、窗口工具栏密度、时间轴、详情、计时控制器与 DayBoundary 的补记默认时段。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供概览与按日时间轴；组合全部编辑弹层的导航锁。
 * [POS]: 嵌入 WorkbenchView；备注与记录草稿共用页面导航保护。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct HistoryView: View {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    let compactToolbar: Bool
    @ViewState private var editorTarget: SessionEditorTarget?
    @ViewState private var pendingDeletion: SessionRecord?
    @ViewState private var showingRecovery = false
    @ViewState private var copied = false
    @ViewState private var showingCompactDetail = false
    @ViewState private var showingNote = false

    private var isPresenting: Bool { editorTarget != nil || showingRecovery || pendingDeletion != nil || showingNote }

    private var timeZone: TimeZone { FocusPresentation.timeZone(for: controller.snapshot) }
    private var selectedSession: SessionRecord? {
        controller.snapshot.sessions.first { $0.id == navigation.selectedSessionID }
    }

    var body: some View {
        reviewContent
        .toolbar {
            if navigation.page == .overview {
                ToolbarItem(id: "review.period", placement: .principal) {
                    Picker(L10n.text("回顾时段", "Date range"), selection: $navigation.period) {
                        ForEach(ReviewPeriod.allCases) { period in
                            Text(period.title).tag(period)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().disabled(isPresenting)
                    .accessibilityIdentifier("review.period")
                }
            } else {
                ReviewDateNavigator(controller: controller, navigation: navigation, compact: compactToolbar, disabled: isPresenting)
            }
            ToolbarItem(id: compactToolbar ? "review.category.compact" : "review.category.full", placement: .navigation) {
                ReviewCategoryPicker(snapshot: controller.snapshot, selection: $navigation.filter, compact: compactToolbar)
                    .disabled(isPresenting)
            }
            if navigation.page == .records {
                ToolbarItem(id: "history.copy", placement: .automatic) {
                    let title = copied ? L10n.text("已复制", "Copied") : L10n.text("复制当天摘要", "Copy daily summary")
                    Button(title, systemImage: copied ? "checkmark" : "doc.on.doc", action: copySummary)
                        .labelStyle(.iconOnly)
                        .help(title)
                        .accessibilityIdentifier("history.copy")
                }
            }
            if navigation.page == .records {
                ToolbarItem(id: "history.add", placement: .automatic) {
                    Button(L10n.text("补记专注", "Add session"), systemImage: "plus") {
                        editorTarget = .manual(on: navigation.selectedDate, now: controller.now, boundary: DayBoundary(controller.snapshot))
                    }
                    .labelStyle(.iconOnly).help(L10n.text("补记专注", "Add session"))
                    .disabled(controller.isRecovering || isPresenting).keyboardShortcut("n", modifiers: .command)
                    .accessibilityIdentifier("history.add")
                }
            }
        }
        .sheet(item: $editorTarget) { SessionEditor(controller: controller, target: $0) }
        .sheet(isPresented: $showingRecovery) { RecoveryEditor(controller: controller) }
        .alert(L10n.text("删除这条记录？", "Delete this session?"), isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }), presenting: pendingDeletion) { session in
            Button(L10n.text("取消", "Cancel"), role: .cancel) { pendingDeletion = nil }
            Button(L10n.text("删除记录", "Delete session"), role: .destructive) {
                if controller.perform({ try controller.deleteSession(id: session.id) }) { navigation.selectedSessionID = nil }
                pendingDeletion = nil
            }
        } message: { session in Text(L10n.text("“\(session.title)”及其全部专注片段将被删除。", "“\(session.title)” and all its focus intervals will be deleted.")) }
        .environment(\.timeZone, timeZone)
        .onChange(of: isPresenting, initial: true) { _, presented in
            navigation.isPagePresenting = presented
        }
        .onAppear { validateFilter(); validateSelection(); if controller.isRecovering { showingRecovery = true } }
        .onChange(of: navigation.page) { _, page in
            if page == .records {
                showingCompactDetail = navigation.selectedSessionID != nil
                validateSelection()
            }
        }
        .onChange(of: navigation.selectedSessionID) { _, id in if id == nil { validateSelection() } }
        .onChange(of: controller.snapshot.categories) { _, _ in validateFilter() }
        .onChange(of: navigation.selectedDate) { _, _ in showingCompactDetail = false; validateSelection(); copied = false }
        .onChange(of: navigation.filter) { _, _ in showingCompactDetail = false; validateSelection(); copied = false }
        .onChange(of: controller.isRecovering) { _, recovering in if recovering { showingRecovery = true } }
        .onChange(of: controller.snapshot.sessions) { _, _ in validateSelection(); copied = false }
        .task(id: copied) {
            if copied { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { copied = false } }
        }
    }

    private var reviewContent: some View {
        VStack(spacing: 0) {
            if controller.errorMessage != nil { ControllerErrorNotice(controller: controller).padding() }
            if controller.isRecovering {
                HStack {
                    Label(L10n.text("有一段时间需要核对，暂未计入统计。", "An interval needs review before it can be counted."), systemImage: "clock.badge.exclamationmark")
                    Spacer()
                    Button(L10n.text("核对时间", "Review time")) { showingRecovery = true }.accessibilityIdentifier("recovery.open")
                }.font(.callout).padding(12)
            }
            if navigation.page == .overview {
                ReviewOverview(controller: controller, navigation: navigation)
            } else { records }
        }
    }

    private var records: some View {
        ReviewRecordsSplit(showingDetail: $showingCompactDetail) {
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                ReviewDayTimeline(snapshot: controller.snapshot, date: navigation.selectedDate,
                                  filter: navigation.filter, now: now,
                                  selectedSessionID: navigation.selectedSessionID, isRecovering: controller.isRecovering,
                                  select: { id in
                    navigation.selectedSessionID = id
                    showingCompactDetail = true
                }, edit: edit, delete: { pendingDeletion = $0 })
                .disabled(isPresenting)
            }
        } detail: {
            if let session = selectedSession {
                SessionDetail(controller: controller, session: session, selectedDate: navigation.selectedDate,
                              onEdit: { edit(session) }, onDelete: { pendingDeletion = session },
                              onNotePresentationChange: { showingNote = $0 })
                    .id(session.id)
            } else {
                VStack(spacing: 12) {
                    Text(navigation.filter == .all ? L10n.text("当天暂无记录", "No records for this day") : L10n.text("当前分类下暂无记录", "No records in this category")).foregroundStyle(.secondary)
                    if navigation.filter != .all {
                        Button(L10n.text("查看全部分类", "Show all categories")) { navigation.filter = .all }
                    }
                }
            }
        }
    }

    private func matchingSessions(now: Date) -> [SessionRecord] {
        TimeMath.summary(snapshot: controller.snapshot, on: navigation.selectedDate, now: now).sessions.filter {
            navigation.filter.includes($0.categoryID)
        }
    }
    private func validateFilter() {
        if case .category(let id) = navigation.filter, !controller.snapshot.categories.contains(where: { $0.id == id }) {
            navigation.filter = .all
        }
    }
    private func validateSelection() {
        let sessions = matchingSessions(now: controller.now)
        if !sessions.contains(where: { $0.id == navigation.selectedSessionID }) {
            navigation.selectedSessionID = ReviewInsights.spans(snapshot: controller.snapshot, on: navigation.selectedDate,
                                                               filter: navigation.filter, now: controller.now).first?.sessionID
                ?? sessions.last?.id
        }
    }
    private func copySummary() {
        let text = ReviewSummary.dayText(snapshot: controller.snapshot, date: navigation.selectedDate, now: controller.now, filter: navigation.filter)
        copied = Clipboard.copy(text)
    }
    private func edit(_ session: SessionRecord) {
        guard !controller.isRecovering else { return }
        if session.status == .running && !controller.perform({ try controller.pause() }) { return }
        if let saved = controller.snapshot.sessions.first(where: { $0.id == session.id }) { editorTarget = SessionEditorTarget(session: saved) }
    }
}
