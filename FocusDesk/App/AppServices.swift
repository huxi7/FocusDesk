/**
 * [INPUT]: 依赖 L10n、WorkspaceWriter、SQLite、后台备份、菜单栏外壳、提醒、仪式与庆祝宿主。
 * [OUTPUT]: 绑定工作区语言，装配共享快照、计划、备注、显示时钟、唯一提醒协调器与唯一反馈协调器；
 *           提供试播动作。提醒试播持有独立浮窗。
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
    @ObservationIgnored private var ritualPanel: RitualPanelHost?
    @ObservationIgnored private var celebrationCard: CelebrationCardHost?
    /// 开发预览的提醒试播宿主。与真实提醒外壳分开，真实求值收不走它，它也不回报动作。
    @ObservationIgnored var reminderTrial: StatusItemController?
    @ObservationIgnored private var activeStore: SQLiteSessionStore?
    @ObservationIgnored private var writer: WorkspaceWriter?

    /// 界面预览走真实宿主；庆祝同时脉冲，仪式只收起不保存，提醒的计时动作落在示例工作区。关闭预览开关时不提供。
    var previewFeedbackActions: PreviewFeedbackActions? {
        guard AppIdentity.currentShowsInterfacePreview else { return nil }
        return PreviewFeedbackActions(
            celebrate: { [weak self] in self?.feedback?.presentCelebration($0) },
            ritual: { [weak self] in self?.ritualPanel?.presentPreview($0) },
            reminder: { [weak self] in self?.presentReminderPanelTrial($0, controller: $1, navigation: $2) },
            stopReminder: { [weak self] in self?.stopReminderTrial() })
    }

    func checkpointStore() {
        activeStore?.checkpointWAL()
    }

    func stopReminderTrial() {
        reminderTrial?.stop()
        reminderTrial = nil
    }

    func openWorkbenchWindow() {
        guard let openWorkbenchAction else {
            controller?.errorMessage = L10n.text("工作台尚未就绪，请重试。", "The dashboard isn’t ready. Try again.")
            return
        }
        openWorkbenchAction()
    }

    private init() {
        L10n.context.apply(nil)
        openStore()
    }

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
            let database = testing ? nil : try (testRoot?.appendingPathComponent("Workspace.sqlite") ?? AppPaths.storeURL())
            let lease = try database.map { try WorkspaceWriter(database: $0) }
            let store = try SQLiteSessionStore(url: database, inMemory: testing)
            let controller = try SessionController(store: store)
            let directory = testRoot?.appendingPathComponent("Backups") ?? (testing
                ? FileManager.default.temporaryDirectory.appendingPathComponent("FocusDesk-UI-\(UUID().uuidString)") : nil)
            let backup = try BackupService(directory: directory)
            L10n.context.bind(to: controller.workspace)
            controller.backupService = backup
            self.activeStore = store
            self.writer = lease
            self.backup = backup
            self.controller = controller
            self.plan = FocusPlanController(workspace: controller.workspace, now: { controller.now })
            navigation.selectedDate = controller.now
            if AppIdentity.currentShowsInterfacePreview && arguments.contains("--show-interface-preview") { navigation.showPreview() }
            startupError = nil
            if !controller.snapshot.sessions.isEmpty || !controller.snapshot.countdowns.isEmpty || controller.snapshot.dailyGoal != nil {
                backup.schedule(controller.snapshot, at: controller.now)
            }
            if statusItem != nil { startReminders() }
        } catch {
            Logger(subsystem: AppIdentity.subsystem, category: "Startup").error("本地存储启动失败，保留原文件。")
            startupError = L10n.text("无法打开本地数据。原始文件已保留。\n\(error.localizedDescription)", "Couldn’t open local data. Your files are intact.\n\(error.localizedDescription)")
        }
    }

    func startReminders() {
        stopReminders()
        guard let controller, let statusItem else {
            statusItem?.render(MenuBarPresentation(text: L10n.text("数据未打开", "Data unavailable"), severity: .normal,
                style: .coloredText, accessibilityText: L10n.text("本地数据暂不可用", "Local data unavailable")))
            return
        }
        let arguments = ProcessInfo.processInfo.arguments
        let interactive = !arguments.contains("--ui-testing")
            && !arguments.contains("--test-data-directory")
            && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        let presence = PresenceMonitor(clock: controller.clock, signals: SystemPresenceSignals())
        let reminders = ReminderCoordinator(controller: controller, presence: presence,
            presenter: statusItem, ticker: .shared, interactive: interactive)
        self.reminders = reminders
        reminders.start()
        startFeedback(controller: controller, statusItem: statusItem, interactive: interactive)
        MenuBarTicker.shared.start(controller: controller)
    }

    func stopReminders() {
        stopReminderTrial()
        stopFeedback()
        reminders?.stop()
        reminders = nil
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
        statusItem.onPanelVisibilityChange = { [weak self, weak feedback, weak ritualPanel] in
            ritualPanel?.refreshPreviewVisibility()
            feedback?.refresh()
            Task { @MainActor in self?.reminders?.refresh() }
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
}
