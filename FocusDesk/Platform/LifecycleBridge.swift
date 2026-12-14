/**
 * [INPUT]: 依赖 L10n、AppKit 生命周期、应用装配根与后台备份等待。
 * [OUTPUT]: 安装提醒协调器及隔离提醒宿主入口；提供写入冲突退出选择，退出最多等待 5 秒备份。
 * [POS]: 平台桥只转发生命周期。计时事实与提醒规则分别留在控制器和 Domain。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import OSLog

@MainActor
final class LifecycleBridge: NSObject, NSApplicationDelegate {
    private var checkpointTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var terminationReplied = true
    private var terminationWait: Task<Void, Never>?
    private var terminationTimeout: Task<Void, Never>?
    private static let backupWaitLimit: Duration = .seconds(5)

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing"), arguments.contains("--ui-dark") {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        AppServices.shared.installStatusItem()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            let isWake = name == NSWorkspace.didWakeNotification
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    Self.saveCheckpoint()
                    AppServices.shared.reminders?.refresh(forceCheckpoint: true, allowsDelivery: isWake)
                    if isWake {
                        if let controller = AppServices.shared.controller { MenuBarTicker.shared.start(controller: controller) }
                    }
                }
            })
        }
        checkpointTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(TimingPolicy.checkpointInterval))
                guard !Task.isCancelled else { return }
                Self.saveCheckpoint()
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--show-test-panel") {
            NSApp.activate(ignoringOtherApps: true)
        }
        if arguments.contains("--show-status-panel"),
           arguments.contains("--test-data-directory") || arguments.contains("--ui-testing") {
            AppServices.shared.statusItem?.openPanel()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard terminationReplied else { return .terminateLater }
        guard let controller = AppServices.shared.controller else { return .terminateNow }
        do {
            try controller.prepareToQuit()
            AppServices.shared.reminders?.refresh(forceCheckpoint: true, allowsDelivery: false)
            checkpointTask?.cancel()
            MenuBarTicker.shared.stop()
            AppServices.shared.stopReminders()
            guard let backup = AppServices.shared.backup, backup.isBusy else { return .terminateNow }
            // 退出保存已提交；后台备份写完或到达上限后再退出，超时不阻止退出。
            terminationReplied = false
            terminationWait = Task { await backup.idle(); replyTermination(timedOut: false) }
            terminationTimeout = Task {
                do { try await Task.sleep(for: Self.backupWaitLimit) }
                catch { return }
                replyTermination(timedOut: true)
            }
            return .terminateLater
        } catch {
            let alert = NSAlert()
            alert.messageText = L10n.text("退出前未能保存", "Couldn’t save before quitting")
            alert.informativeText = L10n.text("\(error.localizedDescription)\n应用将继续运行。请重试退出。", "\(error.localizedDescription)\nFocusDesk will stay open. Try quitting again.")
            alert.alertStyle = .warning
            alert.addButton(withTitle: L10n.text("返回应用", "Back to FocusDesk"))
            if error as? FocusDeskError == .workspaceChanged {
                alert.informativeText = L10n.text("\(error.localizedDescription)\n退出将放弃本窗口未保存的更改。", "\(error.localizedDescription)\nQuitting will discard unsaved changes in this window.")
                alert.addButton(withTitle: L10n.text("保留磁盘数据并退出", "Keep saved data and quit"))
            }
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertSecondButtonReturn { return .terminateNow }
            return .terminateCancel
        }
    }

    private func replyTermination(timedOut: Bool) {
        guard !terminationReplied else { return }
        terminationReplied = true
        terminationWait?.cancel()
        terminationTimeout?.cancel()
        if timedOut { Logger(subsystem: AppIdentity.subsystem, category: "Lifecycle").error("退出时后台备份未在 5 秒内完成，照常退出。") }
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        checkpointTask?.cancel()
        AppServices.shared.stopStatusItem()
        AppServices.shared.checkpointStore()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
    }

    private static func saveCheckpoint() {
        guard let controller = AppServices.shared.controller, controller.currentSession?.status == .running else { return }
        controller.perform { try controller.checkpoint() }
    }
}
