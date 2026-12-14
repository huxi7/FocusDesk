/**
 * [INPUT]: 依赖 L10n、BackupService 的备份状态、BackupTransfer 的文件动作、AboutSettingsCard 和共享设置控件。
 * [OUTPUT]: 提供 DataSettings：最近成功备份、导出与恢复入口、保留规则说明、版本与意见反馈。
 * [POS]: 设置的数据分区。只呈现状态并转发动作；文件面板与后台动作由 BackupTransfer 执行。
 *        保留规则收进信息图标：悬停显示，点击弹出，不占用常驻段落。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct DataSettings: View {
    let controller: SessionController
    let backup: BackupService
    let transfer: BackupTransfer
    @ViewState private var showsRetention = false

    static var retentionNote: String { L10n.text("每日备份按日保留 7 份、按周 4 份、按月 12 份。恢复前自动保存当前数据。", "FocusDesk keeps 7 daily, 4 weekly and 12 monthly backups. A safety copy is saved before restoring.") }

    var body: some View {
        SettingsPage {
            backupSection
            AboutSettingsCard()
        }
    }

    // MARK: - 本机备份

    private var backupSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                SettingsRow(L10n.text("最近成功备份", "Last backup")) {
                    if let date = backup.lastSuccess {
                        Text(FocusPresentation.dayLabel(date, timeZone: FocusPresentation.timeZone(for: controller.snapshot),
                                                        format: "yyyy/M/d HH:mm"))
                            .monospacedDigit().textSelection(.enabled)
                    } else {
                        Text(L10n.text("尚无成功备份", "No backups yet")).foregroundStyle(.secondary)
                    }
                }
                if let error = backup.lastError, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.red).textSelection(.enabled)
                }
                Divider()
                HStack(spacing: FocusDesign.Space.control) {
                    Button(L10n.text("导出备份…", "Export backup…"), systemImage: "square.and.arrow.up") { transfer.exportBackup() }
                        .accessibilityIdentifier("settings.export")
                    Button(L10n.text("从备份恢复…", "Restore from backup…"), systemImage: "arrow.counterclockwise") { transfer.prepareImport() }
                        .accessibilityIdentifier("settings.import")
                    Spacer(minLength: 0)
                }
                .buttonStyle(.bordered).disabled(transfer.isTransferring)
                if let message = transfer.message {
                    Text(message)
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.transferResult")
                }
            }
        } label: {
            HStack(spacing: FocusDesign.Space.control) {
                Text(L10n.text("本机备份", "Local backups"))
                Button(L10n.text("备份保留规则", "Backup retention"), systemImage: "info.circle") { showsRetention.toggle() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .font(.body).foregroundStyle(.secondary)
                    .help(Self.retentionNote)
                    .accessibilityHint(Self.retentionNote)
                    .accessibilityIdentifier("settings.backupInfo")
                    .popover(isPresented: $showsRetention, arrowEdge: .bottom) {
                        Text(Self.retentionNote)
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                            .frame(width: 240, alignment: .leading)
                            .padding(FocusDesign.Space.row)
                    }
            }
        }
    }
}
