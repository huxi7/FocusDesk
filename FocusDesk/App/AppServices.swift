/**
 * [INPUT]: 依赖 SQLite、后台备份、菜单栏外壳、系统提醒服务，以及仪式面板与达成小卡两个宿主。
 * [OUTPUT]: 装配共享快照、计划、备注、显示时钟、唯一提醒协调器与唯一反馈协调器；
 *           提供浮窗的收束入口与开发预览的试播动作；持有提醒试播宿主。
 * [POS]: 应用依赖根；系统菜单栏观察外壳与呈现值，隔离验收关闭主动系统提醒与正向反馈。
 *        各线只认识协议，具体宿主在这里接到一起。仪式面板锚在状态项下方，
 *        浮窗可见性变化恢复让位中的试播；试播结束重新求值真实仪式。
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
    @ObservationIgnored var feedback: FeedbackCoordinator?
    @ObservationIgnored var openWorkbenchAction: (() -> Void)?
    @ObservationIgnored private var notificationService: ReminderNotifications?
    @ObservationIgnored private var ritualPanel: RitualPanelHost?
    @ObservationIgnored private var celebrationCard: CelebrationCardHost?
    /// 开发预览的提醒试播宿主。与真实提醒外壳分开，真实求值收不走它，它也不回报动作。
    @ObservationIgnored var reminderTrial: StatusItemController?

    /// 浮窗“收束今天”的动作。资格由反馈协调器按规则核对。
    func wrapUpToday() { feedback?.presentManualRitual() }

    /// 开发预览走真实宿主；庆祝同时脉冲，仪式只收起不保存，提醒的计时动作落在示例工作区。正式身份不提供。
    var previewFeedbackActions: PreviewFeedbackActions? {
        guard AppIdentity.current.supportsInterfacePreview else { return nil }
        return PreviewFeedbackActions(
            celebrate: { [weak self] in self?.feedback?.presentCelebration($0) },
            ritual: { [weak self] in self?.ritualPanel?.presentPreview($0) },
            reminder: { [weak self] in self?.presentReminderTrial($0, controller: $1, navigation: $2) })
    }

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
        startFeedback(controller: controller, statusItem: statusItem, interactive: interactive)
        MenuBarTicker.shared.start(controller: controller)
        refreshNotificationAuthorization()
    }

    func stopReminders() {
        stopFeedback()
        reminders?.stop()
        reminders = nil
        notificationService = nil
    }

    // MARK: - 正向反馈

    private func startFeedback(controller: SessionController, statusItem: StatusItemController, interactive: Bool) {
        // 两个宿主都只弱引用状态项：状态项拆除后，面板退到主屏幕右上角。
        let ritualPanel = RitualPanelHost(anchor: { [weak statusItem] in statusItem?.statusButtonScreenFrame },
                                          isBlocked: { [weak statusItem] in statusItem?.isPanelVisible ?? false })
        let celebrationCard = CelebrationCardHost(visibleFrame: { [weak statusItem] in
            // 小卡跟随状态项所在的屏幕。
            let frame = RitualPanelHost.screenVisibleFrame(for: statusItem?.statusButtonScreenFrame)
            return frame.isEmpty ? nil : frame
        })
        let feedback = FeedbackCoordinator(controller: controller, ticker: .shared, pulse: statusItem,
                                           celebration: celebrationCard, ritual: ritualPanel, interactive: interactive)
        // 仪式面板不与日常浮窗、提醒浮窗叠放；它们开合后重新求值，面板随之让位或恢复。
        statusItem.onPanelVisibilityChange = { [weak feedback, weak ritualPanel] in
            ritualPanel?.refreshPreviewVisibility()
            feedback?.refresh()
        }
        ritualPanel.onPreviewEnd = { [weak feedback] in feedback?.refresh() }
        self.ritualPanel = ritualPanel
        self.celebrationCard = celebrationCard
        self.feedback = feedback
        feedback.start()
    }

    private func stopFeedback() {
        statusItem?.onPanelVisibilityChange = nil
        ritualPanel?.onPreviewEnd = nil
        feedback?.stop()
        feedback = nil
        celebrationCard?.stop()
        celebrationCard = nil
        ritualPanel?.stop()
        ritualPanel = nil
    }

    func refreshNotificationAuthorization() {
        guard let notificationService else { return }
        Task { [weak self, weak notificationService] in
            await notificationService?.refreshAuthorization()
            self?.reminders?.refresh()
        }
    }
}
