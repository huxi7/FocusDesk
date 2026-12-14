/**
 * [INPUT]: 依赖 L10n、EditorSheet、已校验快照、BackupService 保护入口、DayBoundary 与控制器替换动作。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供 PreparedImport 与备份替换摘要；完整保护基线覆盖提醒偏好、到达与提醒账本。
 * [POS]: 防止预览期间新增数据落在保护范围外；变化后在后台重新保护，期间禁用确认，完成后重新请求确认。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

struct PreparedImport: Identifiable {
    let id = UUID()
    let candidate: WorkspaceSnapshot
    let original: WorkspaceSnapshot
    let protectionURL: URL
    let fileName: String
}

struct ImportReview: View {
    @Bindable var controller: SessionController
    @Bindable var backup: BackupService
    let prepared: PreparedImport
    let onComplete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState private var protectedSnapshot: WorkspaceSnapshot
    @ViewState private var protectionURL: URL
    @ViewState private var changedMessage: String?
    @ViewState private var protecting = false

    init(controller: SessionController, backup: BackupService, prepared: PreparedImport, onComplete: @escaping () -> Void) {
        self.controller = controller
        self.backup = backup
        self.prepared = prepared
        self.onComplete = onComplete
        _protectedSnapshot = State(initialValue: prepared.original)
        _protectionURL = State(initialValue: prepared.protectionURL)
    }

    var body: some View {
        EditorSheet(title: L10n.text("从备份恢复", "Restore from backup"), controller: controller, width: FocusDesign.recordEditorWidth) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                GroupBox {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        EditorRow(L10n.text("文件", "File")) { Text(prepared.fileName) }
                        EditorRow(L10n.text("工作记录", "Records")) { Text(L10n.text("\(prepared.candidate.sessions.count) 条", "\(prepared.candidate.sessions.count)")) }
                        EditorRow(L10n.text("专注片段", "Focus intervals")) { Text(L10n.text("\(prepared.candidate.sessions.reduce(0) { $0 + $1.segments.count }) 段", "\(prepared.candidate.sessions.reduce(0) { $0 + $1.segments.count })")) }
                        EditorRow(L10n.text("分类", "Categories")) { Text(L10n.text("\(prepared.candidate.categories.count) 个", "\(prepared.candidate.categories.count)")) }
                        EditorRow(L10n.text("倒计时", "Countdowns")) { Text(L10n.text("\(prepared.candidate.countdowns.count) 个", "\(prepared.candidate.countdowns.count)")) }
                        EditorRow(L10n.text("每日目标", "Daily goal")) { Text(prepared.candidate.dailyGoal?.isEnabled == true ? L10n.text("已设置", "Enabled") : L10n.text("未启用", "Off")) }
                        if let goal = prepared.candidate.dailyGoal {
                            EditorRow(L10n.text("目标 / 保底", "Goal / Minimum")) {
                                Text("\(FocusPresentation.shortDuration(goal.targetSeconds)) / \(FocusPresentation.shortDuration(goal.floorSeconds))")
                            }
                        }
                        EditorRow(L10n.text("收工时间", "Wrap-up time")) {
                            Text(String(format: "%02d:%02d", prepared.candidate.endOfDayMinutes / 60,
                                        prepared.candidate.endOfDayMinutes % 60)).monospacedDigit()
                        }
                        EditorRow(L10n.text("显示与提醒", "Display and reminders")) {
                            Text(prepared.candidate.reminderPreferences == protectedSnapshot.reminderPreferences ? L10n.text("与当前一致", "Same as current") : L10n.text("将替换当前设置", "Will replace current settings"))
                        }
                        EditorRow(L10n.text("到达记录", "Arrival history")) { Text(L10n.days(prepared.candidate.arrivals.count)) }
                        EditorRow(L10n.text("提醒账本", "Reminder history")) { Text(L10n.days(prepared.candidate.reminderLedger.count)) }
                        EditorRow(L10n.text("记录日期", "Date range")) { Text(dateRange(prepared.candidate)) }
                        EditorRow(L10n.text("统计时区", "Time zone")) { Text(prepared.candidate.timeZoneIdentifier) }
                        if prepared.candidate.recovery?.isPending == true {
                            Text(L10n.text("这份备份包含待确认时间，恢复后仍需核对。", "This backup includes time you’ll need to review after restoring."))
                                .foregroundStyle(.secondary)
                        }
                    }
                } label: { Text(L10n.text("选中的备份", "Selected backup")) }
                GroupBox {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        Text(L10n.text("当前的 \(protectedSnapshot.sessions.count) 条记录和 \(protectedSnapshot.categories.count) 个分类将被备份内容替换。每日目标、倒计时、语言、菜单栏与提醒设置、到达记录和提醒账本也将一起替换。", "This backup will replace your records (\(protectedSnapshot.sessions.count)), categories (\(protectedSnapshot.categories.count)), daily goal, countdowns, settings, arrivals and reminder history."))
                        Text(L10n.text("保护快照已保存。未结束记录保持暂停，恢复后不会自动开始计时。", "A safety copy has been saved. Unfinished sessions will stay paused after restoring."))
                            .foregroundStyle(.secondary)
                        Button(L10n.text("在 Finder 中查看保护快照", "Show safety copy in Finder"), systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([protectionURL])
                        }
                        if let changedMessage {
                            Label(changedMessage, systemImage: "arrow.clockwise")
                                .foregroundStyle(.orange)
                        }
                    }
                } label: { Text(L10n.text("替换影响", "What will change")) }
            }
        } actions: {
            Button(L10n.text("取消", "Cancel"), role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button(L10n.text("替换现有数据", "Replace existing data"), role: .destructive, action: replace)
                .disabled(protecting)
                .accessibilityIdentifier("settings.confirmImport")
        }
    }

    private func dateRange(_ snapshot: WorkspaceSnapshot) -> String {
        let dates = snapshot.sessions.flatMap { session in
            if session.segments.isEmpty { return [session.createdAt] }
            return session.segments.flatMap { [$0.startedAt, $0.endedAt ?? snapshot.exportedAt] }
        }
        guard let first = dates.min(), let last = dates.max() else { return L10n.text("没有工作记录", "No records") }
        // 日期范围按备份自身的统计日显示，日界前的片段归入前一日。
        let boundary = DayBoundary(snapshot)
        return "\(FocusPresentation.date(boundary.start(containing: first), timeZone: boundary.timeZone)) — \(FocusPresentation.date(boundary.start(containing: last), timeZone: boundary.timeZone))"
    }

    private func replace() {
        guard controller.snapshot == protectedSnapshot else {
            protecting = true
            Task {
                _ = await controller.performAsync {
                    if controller.currentSession?.status == .running { try controller.pause() }
                    let current = controller.snapshot
                    protectionURL = try await backup.protect(current, now: controller.now)
                    protectedSnapshot = current
                    changedMessage = L10n.text("预览期间数据有变化。保护快照已更新，请核对后再次确认。", "Your data changed during the preview. The safety copy has been updated. Review and confirm again.")
                }
                protecting = false
            }
            return
        }
        _ = controller.perform {
            try controller.replace(with: prepared.candidate, expectedOriginal: protectedSnapshot)
            onComplete()
            dismiss()
        }
    }
}
