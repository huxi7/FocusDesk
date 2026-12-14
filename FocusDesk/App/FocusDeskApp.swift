/**
 * [INPUT]: 依赖 L10n、AppServices、系统 MenuBarExtra 与 SwiftUI 工作台 Scene。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 装配系统菜单栏、唯一工作台和验收窗口；命令打开工作台与设置。
 *           标签读取呈现值、脉冲帧与菜单展开态。三级试播由装配根路由；浮窗试播使用独立外壳。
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
                          onReminderAction: { services.statusItem?.reportReminderAction($0) })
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
                Label(L10n.text("\(AppIdentity.current.displayName) · 数据未打开", "\(AppIdentity.current.displayName) · Data unavailable"), systemImage: "exclamationmark.circle")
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
            || (AppIdentity.currentShowsInterfacePreview && ProcessInfo.processInfo.arguments.contains("--show-interface-preview")) ? .presented : .suppressed)
        .commands { WorkbenchCommands(services: services) }

        Window(L10n.text("\(AppIdentity.current.displayName) 测试面板", "\(AppIdentity.current.displayName) Test Panel"), id: "test-panel") {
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
            Button(L10n.text("设置…", "Settings…")) {
                navigation.showSettings()
                openWorkbench()
            }.keyboardShortcut(",", modifiers: .command)
        }
        CommandMenu(L10n.text("工作台", "Dashboard")) {
            Button(L10n.text("打开工作台", "Open dashboard"), action: openWorkbench)
                .keyboardShortcut("1", modifiers: .command)
            if AppIdentity.currentShowsInterfacePreview {
                Button(L10n.text("界面预览", "Interface preview")) { navigation.showPreview(); openWorkbench() }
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
        statusItem?.stop()
        statusItem = nil
    }

    /// 开发预览的提醒试播。每次新建一个提醒外壳：同样的窗口、锚点与非激活行为，
    /// 内容绑定示例工作区。它不接提醒协调器：不经引擎，计时动作只写示例工作区。
    func presentReminderPanelTrial(_ prompt: ReminderPrompt, controller: SessionController, navigation: WorkbenchNavigation) {
        stopReminderTrial()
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
                      closePanelAction: { [weak status] in status?.closePanel() })
        } else {
            StartupFailureView(services: services)
        }
    }
}

private struct StartupFailureView: View {
    @Bindable var services: AppServices

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L10n.text("本地数据暂不可用", "Local data unavailable"), systemImage: "externaldrive.badge.exclamationmark")
                .font(.headline)
            Text(services.startupError ?? L10n.text("正在打开数据…", "Opening data…")).font(.callout).textSelection(.enabled)
            HStack {
                Button(L10n.text("重试", "Retry")) { services.openStore() }
                Button(L10n.text("退出", "Quit")) { NSApp.terminate(nil) }
            }
        }
        .padding(20)
        .frame(width: 340)
    }
}
