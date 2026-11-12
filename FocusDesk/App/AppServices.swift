/**
 * [INPUT]: 依赖 SQLite、后台备份、菜单栏外壳与系统提醒服务。
 * [OUTPUT]: 装配共享快照、计划、备注、显示时钟与唯一提醒协调器。
 * [POS]: 应用依赖根；系统菜单栏观察外壳与呈现值，隔离验收关闭主动系统提醒。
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
    let completion = SessionCompletion()
    var startupError: String?
    var statusItem: StatusItemController?
    @ObservationIgnored var reminders: ReminderCoordinator?
    @ObservationIgnored var openWorkbenchAction: (() -> Void)?
    @ObservationIgnored private var notificationService: ReminderNotifications?

    func openWorkbenchWindow() {
        guard let openWorkbenchAction else {
            controller?.errorMessage = "工作台尚未就绪，请重试。"
            return
        }
        openWorkbenchAction()
    }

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
                backup.schedule(controller.snapshot, at: controller.now)
            }
            if statusItem != nil { startReminders() }
        } catch {
            Logger(subsystem: "local.focusdesk.app", category: "Startup").error("本地存储启动失败，保留原文件。")
            startupError = "无法打开本地数据。原始文件已保留。\n\(error.localizedDescription)"
        }
    }

    func startReminders() {
        stopReminders()
        guard let controller, let statusItem else {
            statusItem?.render(MenuBarPresentation(text: "数据未打开", severity: .normal,
                style: .coloredText, accessibilityText: "本地数据暂不可用"))
            return
        }
        let arguments = ProcessInfo.processInfo.arguments
        let interactive = !arguments.contains("--ui-testing")
            && !arguments.contains("--test-data-directory")
            && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        let presence = PresenceMonitor(clock: controller.clock, signals: SystemPresenceSignals())
        let notifications = ReminderNotifications(center: SystemReminderNotificationCenter())
        let reminders = ReminderCoordinator(controller: controller, presence: presence,
            notifications: notifications, presenter: statusItem, ticker: .shared, interactive: interactive)
        notifications.onDeliveryFailure = { [weak reminders] id in reminders?.notificationDeliveryFailed(id) }
        notificationService = notifications
        self.reminders = reminders
        reminders.start()
        MenuBarTicker.shared.start(controller: controller)
        refreshNotificationAuthorization()
    }

    func stopReminders() {
        reminders?.stop()
        reminders = nil
        notificationService = nil
    }

    func refreshNotificationAuthorization() {
        guard let notificationService else { return }
        Task { [weak self, weak notificationService] in
            await notificationService?.refreshAuthorization()
            self?.reminders?.refresh()
        }
    }
}
