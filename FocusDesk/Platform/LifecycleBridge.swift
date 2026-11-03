/**
 * [INPUT]: 依赖 AppKit 应用事件、NSWorkspace 睡眠事件。
 * [OUTPUT]: 转发低频检查点、退出保存与正常唤醒。
 * [POS]: 平台桥不计算时长；计时事实留在控制器。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit

@MainActor
final class LifecycleBridge: NSObject, NSApplicationDelegate {
    private var checkpointTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing"), arguments.contains("--ui-dark") {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        MenuBarTicker.shared.start()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Self.saveCheckpoint() }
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
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller = AppServices.shared.controller else { return .terminateNow }
        do {
            try controller.prepareToQuit()
            checkpointTask?.cancel()
            MenuBarTicker.shared.stop()
            return .terminateNow
        } catch {
            let alert = NSAlert()
            alert.messageText = "退出前未能保存"
            alert.informativeText = "\(error.localizedDescription)\n应用将继续运行。请重试退出。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "返回应用")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return .terminateCancel
        }
    }

    private static func saveCheckpoint() {
        guard let controller = AppServices.shared.controller, controller.currentSession?.status == .running else { return }
        controller.perform { try controller.checkpoint() }
    }
}
