/**
 * [INPUT]: 依赖工作台导航、内容分栏、工具栏和计时控制器。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 概览只提供统计筛选；记录页提供复制、补记和现有记录编辑。
 * [POS]: 嵌入 WorkbenchView；记录编辑时锁定页面，不创建侧栏或普通窗口。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

struct HistoryView: View {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    @ViewState private var editorTarget: SessionEditorTarget?
    @ViewState private var pendingDeletion: SessionRecord?
    @ViewState private var showingRecovery = false
    @ViewState private var copied = false
    @ViewState private var compactToolbar = false

    private var timeZone: TimeZone { FocusPresentation.timeZone(for: controller.snapshot) }
    private var selectedSession: SessionRecord? {
        controller.snapshot.sessions.first { $0.id == navigation.selectedSessionID }
    }
    private var calendar: Calendar { TimeMath.calendar(timeZone: timeZone) }

    var body: some View {
        reviewContent
        .onGeometryChange(for: Bool.self) { $0.size.width < 720 } action: { compactToolbar = $0 }
        .toolbar {
            if navigation.page == .overview {
                ToolbarItem(id: "review.period", placement: .principal) {
                    Picker("回顾时段", selection: $navigation.period) {
                        ForEach(ReviewPeriod.allCases) { period in
                            Text(period.rawValue).tag(period)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("review.period")
                }
            } else {
                ReviewDateNavigator(controller: controller, navigation: navigation, compact: compactToolbar)
            }
            ToolbarItem(id: compactToolbar ? "review.category.compact" : "review.category.full", placement: .navigation) {
                ReviewCategoryPicker(snapshot: controller.snapshot, selection: $navigation.filter, compact: compactToolbar)
            }
            if navigation.page == .records {
                ToolbarItem(id: "history.copy", placement: .automatic) {
                    Button(copied ? "已复制" : "复制当天摘要", systemImage: copied ? "checkmark" : "doc.on.doc", action: copySummary)
                        .labelStyle(.iconOnly)
                        .help(copied ? "已复制" : "复制当天摘要")
                        .accessibilityIdentifier("history.copy")
                }
            }
            if navigation.page == .records {
                ToolbarItem(id: "history.add", placement: .automatic) {
                    Button("补记专注", systemImage: "plus") {
                        editorTarget = .manual(on: navigation.selectedDate, now: controller.now, timeZone: timeZone)
                    }
                    .labelStyle(.iconOnly).help("补记专注")
                    .disabled(controller.isRecovering).keyboardShortcut("n", modifiers: .command)
                    .accessibilityIdentifier("history.add")
                }
            }
        }
        .sheet(item: $editorTarget) { SessionEditor(controller: controller, target: $0) }
        .sheet(isPresented: $showingRecovery) { RecoveryEditor(controller: controller) }
        .alert("删除这条记录？", isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }), presenting: pendingDeletion) { session in
            Button("取消", role: .cancel) { pendingDeletion = nil }
            Button("删除记录", role: .destructive) {
                if controller.perform({ try controller.deleteSession(id: session.id) }) { navigation.selectedSessionID = nil }
                pendingDeletion = nil
            }
        } message: { session in Text("“\(session.title)”及其全部专注片段将被删除。") }
        .environment(\.timeZone, timeZone)
        .onChange(of: editorTarget != nil || showingRecovery || pendingDeletion != nil, initial: true) { _, presented in
            navigation.isPagePresenting = presented
        }
        .onAppear { validateFilter(); validateSelection(); if controller.isRecovering { showingRecovery = true } }
        .onChange(of: navigation.page) { _, page in if page == .records { validateSelection() } }
        .onChange(of: navigation.selectedSessionID) { _, id in if id == nil { validateSelection() } }
        .onChange(of: controller.snapshot.categories) { _, _ in validateFilter() }
        .onChange(of: navigation.selectedDate) { _, _ in validateSelection(); copied = false }
        .onChange(of: navigation.filter) { _, _ in validateSelection(); copied = false }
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
                    Label("有一段时间需要核对，暂未计入统计。", systemImage: "clock.badge.exclamationmark")
                    Spacer()
                    Button("核对时间") { showingRecovery = true }.accessibilityIdentifier("recovery.open")
                }.font(.callout).padding(12)
            }
            if navigation.page == .overview {
                ReviewOverview(controller: controller, navigation: navigation)
            } else { records }
        }
    }

    private var records: some View {
        ReviewRecordsSplit {
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                recordList(at: now)
            }
        } detail: {
            if let session = selectedSession {
                SessionDetail(controller: controller, session: session, selectedDate: navigation.selectedDate,
                              onEdit: { edit(session) }, onDelete: { pendingDeletion = session })
                    .id(session.id)
            } else {
                VStack(spacing: 12) {
                    Text(navigation.filter == .all ? "当天暂无记录" : "当前分类下暂无记录").foregroundStyle(.secondary)
                    if navigation.filter != .all {
                        Button("查看全部分类") { navigation.filter = .all }
                    }
                }
            }
        }
    }

    private func recordList(at now: Date) -> some View {
        let sessions = matchingSessions(now: now)
        let total = sessions.reduce(0) { $0 + TimeMath.contribution(of: $1, on: navigation.selectedDate, timeZone: timeZone, now: now) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("当日投入")
                Spacer()
                Text(TimeMath.formatDuration(total)).monospacedDigit()
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 10)
            ScrollViewReader { proxy in
                List(selection: $navigation.selectedSessionID) {
                    ForEach(sessions) { session in
                        HistoryRecordRow(session: session, date: navigation.selectedDate, snapshot: controller.snapshot, now: now)
                            .tag(session.id).id(session.id)
                            .contextMenu {
                                Button("编辑记录…") { edit(session) }.disabled(controller.isRecovering)
                                Button("删除记录", role: .destructive) { pendingDeletion = session }
                                    .disabled(controller.isRecovering || session.status == .running)
                            }
                    }
                }
                .listStyle(.inset)
                .onAppear { if let id = navigation.selectedSessionID { proxy.scrollTo(id) } }
                .onChange(of: navigation.selectedSessionID) { _, id in if let id { proxy.scrollTo(id) } }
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
        if !sessions.contains(where: { $0.id == navigation.selectedSessionID }) { navigation.selectedSessionID = sessions.first?.id }
    }
    private func copySummary() {
        let text = ReviewSummary.dayText(snapshot: controller.snapshot, date: navigation.selectedDate, now: controller.now, filter: navigation.filter)
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(text, forType: .string)
    }
    private func edit(_ session: SessionRecord) {
        guard !controller.isRecovering else { return }
        if session.status == .running && !controller.perform({ try controller.pause() }) { return }
        if let saved = controller.snapshot.sessions.first(where: { $0.id == session.id }) { editorTarget = SessionEditorTarget(session: saved) }
    }
}

private struct HistoryRecordRow: View {
    let session: SessionRecord
    let date: Date
    let snapshot: WorkspaceSnapshot
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(session.title).font(.body.weight(.medium)).lineLimit(2)
            HStack(spacing: 5) {
                Text(FocusPresentation.categoryName(session.categoryID, in: snapshot)).lineLimit(1)
                Spacer(minLength: 5)
                Text(TimeMath.formatDuration(TimeMath.contribution(of: session, on: date, timeZone: FocusPresentation.timeZone(for: snapshot), now: now)))
                    .monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
            if session.status != .ended {
                Text(FocusPresentation.status(session.status)).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 5).accessibilityElement(children: .combine)
            .accessibilityIdentifier("history.record.\(session.id.uuidString)")
    }
}
