/**
 * [INPUT]: 依赖 EditorSheet、已校验快照、BackupService 保护入口、DayBoundary 与控制器替换动作。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供 PreparedImport 与共享卡片、固定动作的替换确认界面。
 * [POS]: 防止预览期间新增数据落在保护范围外；变化后重新请求确认。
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

    init(controller: SessionController, backup: BackupService, prepared: PreparedImport, onComplete: @escaping () -> Void) {
        self.controller = controller
        self.backup = backup
        self.prepared = prepared
        self.onComplete = onComplete
        _protectedSnapshot = State(initialValue: prepared.original)
        _protectionURL = State(initialValue: prepared.protectionURL)
    }

    var body: some View {
        EditorSheet(title: "从备份恢复", controller: controller, width: FocusDesign.recordEditorWidth) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                GroupBox {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        EditorRow("文件") { Text(prepared.fileName) }
                        EditorRow("工作记录") { Text("\(prepared.candidate.sessions.count) 条") }
                        EditorRow("专注片段") { Text("\(prepared.candidate.sessions.reduce(0) { $0 + $1.segments.count }) 段") }
                        EditorRow("分类") { Text("\(prepared.candidate.categories.count) 个") }
                        EditorRow("倒计时") { Text("\(prepared.candidate.countdowns.count) 个") }
                        EditorRow("每日目标") { Text(prepared.candidate.dailyGoal?.isEnabled == true ? "已设置" : "未启用") }
                        EditorRow("记录日期") { Text(dateRange(prepared.candidate)) }
                        EditorRow("统计时区") { Text(prepared.candidate.timeZoneIdentifier) }
                        if prepared.candidate.recovery?.isPending == true {
                            Text("这份备份包含待确认时间，恢复后仍需核对。")
                                .foregroundStyle(.secondary)
                        }
                    }
                } label: { Text("选中的备份") }
                GroupBox {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        Text("当前的 \(protectedSnapshot.sessions.count) 条记录和 \(protectedSnapshot.categories.count) 个分类将被备份内容替换。每日目标和倒计时也将一起替换。")
                        Text("保护快照已保存。未结束记录保持暂停，恢复后不会自动开始计时。")
                            .foregroundStyle(.secondary)
                        Button("在 Finder 中查看保护快照", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([protectionURL])
                        }
                        if let changedMessage {
                            Label(changedMessage, systemImage: "arrow.clockwise")
                                .foregroundStyle(.orange)
                        }
                    }
                } label: { Text("替换影响") }
            }
        } actions: {
            Button("取消", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button("替换现有数据", role: .destructive, action: replace)
                .accessibilityIdentifier("settings.confirmImport")
        }
    }

    private func dateRange(_ snapshot: WorkspaceSnapshot) -> String {
        let dates = snapshot.sessions.flatMap { session in
            if session.segments.isEmpty { return [session.createdAt] }
            return session.segments.flatMap { [$0.startedAt, $0.endedAt ?? snapshot.exportedAt] }
        }
        guard let first = dates.min(), let last = dates.max() else { return "没有工作记录" }
        // 日期范围按备份自身的统计日显示，日界前的片段归入前一日。
        let boundary = DayBoundary(snapshot)
        return "\(FocusPresentation.date(boundary.start(containing: first), timeZone: boundary.timeZone)) — \(FocusPresentation.date(boundary.start(containing: last), timeZone: boundary.timeZone))"
    }

    private func replace() {
        _ = controller.perform {
            if controller.snapshot != protectedSnapshot {
                if controller.currentSession?.status == .running { try controller.pause() }
                protectionURL = try backup.protect(controller.snapshot, now: controller.now)
                protectedSnapshot = controller.snapshot
                changedMessage = "预览期间数据有变化。保护快照已更新，请核对后再次确认。"
                return
            }
            try controller.replace(with: prepared.candidate)
            onComplete()
            dismiss()
        }
    }
}
