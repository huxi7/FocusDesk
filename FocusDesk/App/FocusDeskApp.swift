/**
 * [INPUT]: 依赖 AppServices、系统 MenuBarExtra 与 SwiftUI 工作台 Scene。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 装配系统菜单栏、唯一工作台和验收窗口；命令打开工作台与设置。
 *           标签读取呈现值、脉冲帧与菜单展开态；浮窗的收束入口交给装配根；工作台注入真实宿主试播；提醒试播另建外壳并绑定示例工作区。
 * [POS]: 日常浮窗交给系统绘制；AppKit 保留主动提醒与通知操作。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI
import AppKit

@main
struct FocusDeskApp: App {
    @NSApplicationDelegateAdaptor(LifecycleBridge.self) private var delegate
    @ViewState private var services = AppServices.shared
    @ViewState private var menuBarTicker = MenuBarTicker.shared

    var body: some Scene {
        MenuBarExtra {
            if let controller = services.controller {
                MenuPanel(controller: controller, navigation: services.navigation, completion: services.completion,
                          onReminderAction: { services.statusItem?.reportReminderAction($0) },
                          wrapUpTodayAction: { services.wrapUpToday() })
                    .background(WindowAttachment { services.statusItem?.attachNativePanel($0) })
                    .onAppear { services.statusItem?.nativePanelDidOpen() }
                    .onDisappear { services.statusItem?.nativePanelDidClose() }
            } else { StartupFailureView(services: services) }
        } label: {
            if let controller = services.controller {
                MenuBarLabel(controller: controller, now: menuBarTicker.now,
                             presentation: services.statusItem?.state.menuBarPresentation,
                             pulseFrame: services.statusItem?.state.goalPulseFrame,
                             highlighted: services.statusItem?.state.mode == .ordinary)
            } else {
                Label("\(AppIdentity.current.displayName) · 数据未打开", systemImage: "exclamationmark.circle")
            }
        }
        .menuBarExtraStyle(.window)

        Window(AppIdentity.current.displayName, id: "workbench") {
            if let controller = services.controller, let plan = services.plan, let backup = services.backup {
                WorkbenchView(controller: controller, plan: plan, backup: backup, navigation: services.navigation)
                    .environment(\.previewFeedback, services.previewFeedbackActions)
            } else { StartupFailureView(services: services) }
        }
        .defaultSize(width: 980, height: 650)
        .windowToolbarStyle(.unified)
        .defaultLaunchBehavior(ProcessInfo.processInfo.arguments.contains("--show-workbench")
            || (AppIdentity.current.supportsInterfacePreview && ProcessInfo.processInfo.arguments.contains("--show-interface-preview")) ? .presented : .suppressed)
        .commands { WorkbenchCommands(services: services) }

        Window("\(AppIdentity.current.displayName) 测试面板", id: "test-panel") {
            if let controller = services.controller { MenuPanel(controller: controller, navigation: services.navigation, completion: services.completion) }
            else { StartupFailureView(services: services) }
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(ProcessInfo.processInfo.arguments.contains("--show-test-panel") ? .presented : .suppressed)
    }
}

private struct WorkbenchCommands: Commands {
    let services: AppServices
    @Environment(\.openWindow) private var openWindow

    private var navigation: WorkbenchNavigation { services.navigation }

    var body: some Commands {
        // ---- 从真实 Scene 环境提取能力；AppKit 宿主不另建工作台 ----
        let action = openWindow
        let _ = services.openWorkbenchAction = {
            action(id: "workbench")
            NSApp.activate(ignoringOtherApps: true)
        }
        CommandGroup(replacing: .appSettings) {
            Button("设置…") {
                navigation.showSettings()
                openWorkbench()
            }.keyboardShortcut(",", modifiers: .command)
        }
        CommandMenu("工作台") {
            Button("打开工作台", action: openWorkbench)
                .keyboardShortcut("1", modifiers: .command)
            if AppIdentity.current.supportsInterfacePreview {
                Button("界面预览") { navigation.showPreview(); openWorkbench() }
            }
        }
    }

    private func openWorkbench() {
        services.statusItem?.closePanel()
        services.openWorkbenchWindow()
    }
}

extension AppServices {
    func installStatusItem() {
        guard statusItem == nil else { return }
        let status = StatusItemController(usesNativeMenuBar: true)
        statusItem = status
        status.setContent(StatusItemContent(services: self, status: status))
        startReminders()
    }

    func stopStatusItem() {
        stopReminders()
        reminderTrial?.stop()
        reminderTrial = nil
        statusItem?.stop()
        statusItem = nil
    }

    /// 开发预览的提醒试播。每次新建一个提醒外壳：同样的窗口、锚点与非激活行为，
    /// 内容绑定示例工作区。它不接提醒协调器：不经引擎，不占额度，计时动作不进入业务工作区。
    func presentReminderTrial(_ prompt: ReminderPrompt, controller: SessionController, navigation: WorkbenchNavigation) {
        reminderTrial?.stop()
        let shell = StatusItemController(usesNativeMenuBar: true)
        reminderTrial = shell
        shell.setContent(MenuPanel(controller: controller, navigation: navigation, statusState: shell.state,
                                   onReminderAction: { [weak shell] in shell?.reportReminderAction($0) },
                                   openWorkbenchAction: {},
                                   closePanelAction: { [weak shell] in shell?.closePanel() }))
        shell.presentReminder(prompt)
    }
}

private struct StatusItemContent: View {
    @Bindable var services: AppServices
    // 外壳持有宿主；内容使用无主引用，避免窗口与内容互相保留。
    unowned let status: StatusItemController

    var body: some View {
        if let controller = services.controller {
            MenuPanel(controller: controller, navigation: services.navigation, completion: services.completion,
                      statusState: status.state,
                      onReminderAction: { [weak status] in status?.reportReminderAction($0) },
                      openWorkbenchAction: services.openWorkbenchWindow,
                      closePanelAction: { [weak status] in status?.closePanel() },
                      wrapUpTodayAction: { services.wrapUpToday() })
        } else {
            StartupFailureView(services: services)
        }
    }
}

private struct StartupFailureView: View {
    @Bindable var services: AppServices

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("本地数据暂不可用", systemImage: "externaldrive.badge.exclamationmark")
                .font(.headline)
            Text(services.startupError ?? "正在打开数据…").font(.callout).textSelection(.enabled)
            HStack {
                Button("重试") { services.openStore() }
                Button("退出") { NSApp.terminate(nil) }
            }
        }
        .padding(20)
        .frame(width: 340)
    }
}
