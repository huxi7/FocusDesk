/**
 * [INPUT]: 依赖 BackupService 的备份状态、BackupTransfer 的文件动作、AppIdentity 的名称与共享设置控件。
 * [OUTPUT]: 提供 DataSettings：最近成功备份、导出与恢复入口、保留规则说明、版本与统计时区。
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

    static let retentionNote = "每日备份按日保留 7 份、按周 4 份、按月 12 份。恢复前自动保存当前数据。"

    var body: some View {
        SettingsPage {
            backupSection
            aboutSection
        }
    }

    // MARK: - 本机备份

    private var backupSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                SettingsRow("最近成功备份") {
                    if let date = backup.lastSuccess {
                        Text(FocusPresentation.dayLabel(date, timeZone: FocusPresentation.timeZone(for: controller.snapshot),
                                                        format: "yyyy/M/d HH:mm"))
                            .monospacedDigit().textSelection(.enabled)
                    } else {
                        Text("尚无成功备份").foregroundStyle(.secondary)
                    }
                }
                if let error = backup.lastError, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.red).textSelection(.enabled)
                }
                Divider()
                HStack(spacing: FocusDesign.Space.control) {
                    Button("导出备份…", systemImage: "square.and.arrow.up") { transfer.exportBackup() }
                        .accessibilityIdentifier("settings.export")
                    Button("从备份恢复…", systemImage: "arrow.counterclockwise") { transfer.prepareImport() }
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
                Text("本机备份")
                Button("备份保留规则", systemImage: "info.circle") { showsRetention.toggle() }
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

    // MARK: - 关于

    private var aboutSection: some View {
        GroupBox {
            SettingsRow(AppIdentity.current.displayName) {
                Text("\(appVersion) · \(controller.snapshot.timeZoneIdentifier)")
                    .foregroundStyle(.secondary).textSelection(.enabled)
                    .accessibilityIdentifier("settings.about")
            }
        } label: { Text("关于") }
    }

    private var appVersion: String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            return "开发版本"
        }
        return "版本 \(version)"
    }
}
