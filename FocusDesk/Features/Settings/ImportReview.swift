/**
 * [INPUT]: 依赖已校验快照、BackupService 保护入口与控制器替换动作。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供 PreparedImport 和可核对的替换确认界面。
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
        VStack(spacing: 0) {
            HStack {
                Text("从备份恢复").font(.headline)
                Spacer()
            }
            .padding(20)
            Divider()
            Form {
                Section("选中的备份") {
                    LabeledContent("文件", value: prepared.fileName)
                    LabeledContent("工作记录", value: "\(prepared.candidate.sessions.count) 条")
                    LabeledContent("专注片段", value: "\(prepared.candidate.sessions.reduce(0) { $0 + $1.segments.count }) 段")
                    LabeledContent("分类", value: "\(prepared.candidate.categories.count) 个")
                    LabeledContent("倒计时", value: "\(prepared.candidate.countdowns.count) 个")
                    LabeledContent("每日目标", value: prepared.candidate.dailyGoal?.isEnabled == true ? "已设置" : "未启用")
                    LabeledContent("记录日期", value: dateRange(prepared.candidate))
                    LabeledContent("统计时区", value: prepared.candidate.timeZoneIdentifier)
                    if prepared.candidate.recovery?.isPending == true {
                        Text("这份备份包含待确认时间，恢复后仍需核对。")
                            .foregroundStyle(.secondary)
                    }
                }
                Section("替换影响") {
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
            }
            .formStyle(.grouped)
            Divider()
            VStack(spacing: 12) {
                ControllerErrorNotice(controller: controller)
                HStack {
                    Button("取消", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("替换现有数据", role: .destructive, action: replace)
                        .accessibilityIdentifier("settings.confirmImport")
                }
            }
            .padding(16)
        }
        .frame(width: 600, height: 610)
    }

    private func dateRange(_ snapshot: WorkspaceSnapshot) -> String {
        let dates = snapshot.sessions.flatMap { session in
            if session.segments.isEmpty { return [session.createdAt] }
            return session.segments.flatMap { [$0.startedAt, $0.endedAt ?? snapshot.exportedAt] }
        }
        guard let first = dates.min(), let last = dates.max() else { return "没有工作记录" }
        let timeZone = FocusPresentation.timeZone(for: snapshot)
        return "\(FocusPresentation.date(first, timeZone: timeZone)) — \(FocusPresentation.date(last, timeZone: timeZone))"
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
