/**
 * [INPUT]: 依赖 AppServices、AppIdentity 与各功能视图。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供菜单栏、唯一工作台和开发预览命令；显式参数可打开验收窗口。
 * [POS]: 应用入口持有浮窗备注草稿；工作台承载计划与记录弹层。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI
import AppKit

@main
struct FocusDeskApp: App {
    @NSApplicationDelegateAdaptor(LifecycleBridge.self) private var delegate
    @ViewState private var services = AppServices.shared
    @ViewState private var completion = SessionCompletion()
    @ViewState private var menuBarTicker = MenuBarTicker.shared

    var body: some Scene {
        MenuBarExtra {
            if let controller = services.controller { MenuPanel(controller: controller, navigation: services.navigation, completion: completion) }
            else { StartupFailureView(services: services) }
        } label: {
            if let controller = services.controller { MenuBarLabel(controller: controller, now: menuBarTicker.now) }
            else { Label("\(AppIdentity.current.displayName) · 数据未打开", systemImage: "exclamationmark.circle") }
        }
        .menuBarExtraStyle(.window)

        Window(AppIdentity.current.displayName, id: "workbench") {
            if let controller = services.controller, let plan = services.plan, let backup = services.backup {
                WorkbenchView(controller: controller, plan: plan, backup: backup, navigation: services.navigation)
            } else { StartupFailureView(services: services) }
        }
        .defaultSize(width: 980, height: 650)
        .windowToolbarStyle(.unified)
        .defaultLaunchBehavior(ProcessInfo.processInfo.arguments.contains("--show-workbench")
            || (AppIdentity.current.supportsInterfacePreview && ProcessInfo.processInfo.arguments.contains("--show-interface-preview")) ? .presented : .suppressed)
        .commands { WorkbenchCommands(navigation: services.navigation) }

        Window("\(AppIdentity.current.displayName) 测试面板", id: "test-panel") {
            if let controller = services.controller { MenuPanel(controller: controller, navigation: services.navigation, completion: completion) }
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(ProcessInfo.processInfo.arguments.contains("--show-test-panel") ? .presented : .suppressed)
    }
}

private struct WorkbenchCommands: Commands {
    let navigation: WorkbenchNavigation
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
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
        openWindow(id: "workbench")
        NSApp.activate(ignoringOtherApps: true)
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
