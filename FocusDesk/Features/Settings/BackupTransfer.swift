/**
 * [INPUT]: 依赖 L10n、SessionController 的异步动作与暂停、BackupService 的导出、读取与保护入口、AppIdentity 的名称与数据目录名。
 * [OUTPUT]: 提供 BackupTransfer：导出备份、读取并保护待恢复备份，发布进行状态、结果文案与待确认的 PreparedImport。
 * [POS]: 数据分区的文件动作。状态由设置页持有，切换分区不中断后台动作，也不丢失待确认的导入。
 *        导入先读取和校验，再暂停计时并保存保护快照；保护成功后才发布 PreparedImport。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import Observation
import UniformTypeIdentifiers

@Observable @MainActor
final class BackupTransfer {
    @ObservationIgnored private let controller: SessionController
    @ObservationIgnored private let backup: BackupService
    /// 导出或读取备份在后台进行时为真，防止重复触发。
    private(set) var isTransferring = false
    private(set) var message: String?
    var preparedImport: PreparedImport?

    init(controller: SessionController, backup: BackupService) {
        self.controller = controller
        self.backup = backup
    }

    func completeImport() { message = L10n.text("恢复完成。", "Restore complete.") }

    // MARK: - 导出

    func exportBackup() {
        message = nil
        let panel = NSSavePanel()
        panel.title = L10n.text("导出 \(AppIdentity.current.displayName) 备份", "Export \(AppIdentity.current.displayName) backup")
        panel.prompt = L10n.text("导出", "Export")
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(AppIdentity.current.dataDirectoryName)-\(exportDate).json"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = controller.snapshot
        let now = controller.now
        isTransferring = true
        Task {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if await controller.performAsync({ try await backup.export(snapshot, to: url, now: now) }) {
                message = L10n.text("已导出到 \(url.lastPathComponent)。", "Exported to \(url.lastPathComponent).")
            }
            isTransferring = false
        }
    }

    private var exportDate: String {
        FocusPresentation.dayLabel(controller.now, timeZone: FocusPresentation.timeZone(for: controller.snapshot),
                                   format: "yyyy-MM-dd")
    }

    // MARK: - 恢复

    func prepareImport() {
        message = nil
        let panel = NSOpenPanel()
        panel.title = L10n.text("选择 \(AppIdentity.current.displayName) 备份", "Choose a \(AppIdentity.current.displayName) backup")
        panel.prompt = L10n.text("读取备份", "Open backup")
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        isTransferring = true
        Task {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            _ = await controller.performAsync {
                let candidate = try await backup.read(from: url, now: controller.now)
                if controller.currentSession?.status == .running { try controller.pause() }
                // 保护的就是确认页比较的原始数据；等待期间若有新提交，确认页会重新保护。
                let original = controller.snapshot
                let protection = try await backup.protect(original, now: controller.now)
                preparedImport = PreparedImport(candidate: candidate, original: original,
                                                protectionURL: protection, fileName: url.lastPathComponent)
            }
            isTransferring = false
        }
    }
}
