/**
 * [INPUT]: 工作台离屏宿主、隔离示例、系统控件与独立剪贴板。
 * [OUTPUT]: 验证意见反馈按钮和窄窗语言切换。按输出目录生成双语截图。
 * [POS]: 复用 WorkbenchRenderingTests 的原生布局断言。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import Testing
@testable import FocusDesk

/// 捕获 SwiftUI 按钮的真实动作。离屏宿主不依赖窗口焦点、鼠标位置或辅助功能权限。
private struct CopyButtonProbe: PrimitiveButtonStyle {
    @MainActor final class Action {
        var trigger: (() -> Void)?
    }
    let action = Action()

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onAppear { action.trigger = { configuration.trigger() } }
    }
}

extension WorkbenchRenderingTests {
    @Test("意见反馈按钮只复制邮箱，重复点击仍写入同一地址")
    func copyFeedbackEmail() async throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let card = AboutSettingsCard(pasteboard: board)
        let probe = CopyButtonProbe()
        let (window, root) = host(card.groupBoxStyle(FocusGroupBoxStyle()).buttonStyle(probe),
                                  size: NSSize(width: 440, height: 160))
        defer { probe.action.trigger = nil; window.contentViewController = nil; window.close() }
        try await settle(root)
        for _ in 0..<2 {
            board.clearContents()
            let trigger = try #require(probe.action.trigger)
            trigger()
            try await settle(root)
            #expect(board.string(forType: .string) == "0x7link@gmail.com")
        }
    }

    @Test("双语工作台窄窗与语言切换", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_LANGUAGE_RENDER_DIR"] != nil))
    func renderLanguages() async throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_LANGUAGE_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let initial = AppLanguage.current
        defer { L10n.context.apply(initial) }
        L10n.context.apply(.english)
        let sample = try PreviewWorkspace()
        let controller = sample.controller
        let backup = try BackupService(directory: output.appendingPathComponent("Backups"))
        let nav = sample.navigation
        let form = SettingsForm(controller: controller)
        form.language.wrappedValue = .english
        L10n.context.bind(to: controller.workspace)
        let page = WorkbenchView(controller: controller, plan: sample.plan, backup: backup, navigation: nav)
        let size = NSSize(width: 780, height: 600)
        nav.showSettings()
        let (window, root) = host(page, size: size, windowChrome: true)
        defer { window.contentViewController = nil; window.close() }
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("FocusDesk/Resources/Info.plist")
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
        let version = try #require(info?["CFBundleShortVersionString"] as? String)
        let loginItem = LoginItemSetting(service: FakeLoginItem(status: .disabled))
        for language in [AppLanguage.chinese, .english] {
            form.language.wrappedValue = language
            try await settle(root)
            let segments = try narrowToolbarSegments(in: window, identifier: "settings.section")
            #expect(segments.label(forSegment: 0) == language.text("显示", "Display"))
            #expect(segments.label(forSegment: 3) == language.text("数据", "Data"))
            let about = SettingsPage { AboutSettingsCard(version: version) }.groupBoxStyle(FocusGroupBoxStyle())
            try await render(about, size: NSSize(width: 570, height: 170), scheme: .light,
                             at: output.appendingPathComponent("about-\(language.rawValue).png"))
            try await render(SettingsView(controller: controller, backup: backup, navigation: nav, loginItem: loginItem),
                             size: NSSize(width: 570, height: 660), scheme: .light,
                             at: output.appendingPathComponent("display-\(language.rawValue).png"))
            try await render(page, size: size, scheme: .light,
                             at: output.appendingPathComponent("settings-\(language.rawValue).png"), windowChrome: true)
        }
        for (section, name) in [(WorkbenchPage.overview, "review-en"), (.records, "records-en"),
                                (.plan, "plan-en"), (.categories, "categories-en"), (.preview, "preview-en")] {
            nav.page = section
            try await render(page, size: size, scheme: .light,
                             at: output.appendingPathComponent("\(name).png"), windowChrome: true)
        }
    }
}
