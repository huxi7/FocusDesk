/**
 * [INPUT]: 依赖 SQLite 存储、备份服务与启动参数。
 * [OUTPUT]: 装配共享快照、计时、计划、导航与备份；显式开发参数定位预览。
 * [POS]: 依赖根；启动失败保留原库并显示可重试错误。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation
import OSLog

@Observable @MainActor
final class AppServices {
    static let shared = AppServices()
    var controller: SessionController?
    var backup: BackupService?
    var plan: FocusPlanController?
    let navigation = WorkbenchNavigation()
    var startupError: String?

    private init() { openStore() }

    func openStore() {
        do {
            let arguments = ProcessInfo.processInfo.arguments
            let testing = arguments.contains("--ui-testing")
                || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            let testRoot: URL?
            if let index = arguments.firstIndex(of: "--test-data-directory"), arguments.indices.contains(index + 1) {
                testRoot = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
                try FileManager.default.createDirectory(at: testRoot!, withIntermediateDirectories: true)
            } else { testRoot = nil }
            let store = try SQLiteSessionStore(url: testRoot?.appendingPathComponent("Workspace.sqlite"), inMemory: testing)
            let controller = try SessionController(store: store)
            let directory = testRoot?.appendingPathComponent("Backups") ?? (testing
                ? FileManager.default.temporaryDirectory.appendingPathComponent("FocusDesk-UI-\(UUID().uuidString)") : nil)
            let backup = try BackupService(directory: directory)
            controller.backupService = backup
            self.backup = backup
            self.controller = controller
            self.plan = FocusPlanController(workspace: controller.workspace, now: { controller.now })
            navigation.selectedDate = controller.now
            if AppIdentity.current.supportsInterfacePreview && arguments.contains("--show-interface-preview") { navigation.showPreview() }
            startupError = nil
            if !controller.snapshot.sessions.isEmpty || !controller.snapshot.countdowns.isEmpty || controller.snapshot.dailyGoal != nil {
                _ = try? backup.backup(controller.snapshot, now: controller.now)
            }
        } catch {
            Logger(subsystem: "local.focusdesk.app", category: "Startup").error("本地存储启动失败，保留原文件。")
            startupError = "无法打开本地数据。原始文件已保留。\n\(error.localizedDescription)"
        }
    }
}
