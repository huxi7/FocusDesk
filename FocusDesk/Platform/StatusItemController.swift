/**
 * [INPUT]: 依赖系统菜单栏按钮、MenuBarExtra 窗口与主动提醒面板。
 * [OUTPUT]: 实现 StatusPresenting；发布菜单栏值，主动提醒保持非激活。
 * [POS]: 正式装配不创建第二个状态项。独立测试可创建自己的状态项和宿主。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

@MainActor
final class StatusItemController: NSObject, StatusPresenting {
    let state = StatusPanelState()
    let panel = StatusPanel()
    let statusItem: NSStatusItem?
    var onReminderAction: ((UUID, ReminderAction) -> Void)?
    private let identity: AppIdentity
    private let statusBar: NSStatusBar
    private let usesNativeMenuBar: Bool
    private weak var nativePanel: NSWindow?
    private var nativePanelVisible: Bool { nativePanel?.isKeyWindow == true }
    private var statusButton: NSStatusBarButton? {
        if let button = statusItem?.button { return button }
        return NSApp.windows.lazy.compactMap { window in
            window.contentView.flatMap(Self.statusButton(in:))
        }.first
    }
    private var container: StatusPanelContainer?
    private var presentation: MenuBarPresentation?
    private var localClicks: Any?
    private var globalClicks: Any?
    private var observers: [NSObjectProtocol] = []
    private var appearanceObserver: NSKeyValueObservation?
    private var contrastObserver: NSObjectProtocol?
    private var resizing = false
    private var updatingTitle = false

    init(identity: AppIdentity = .current, statusBar: NSStatusBar = .system, usesNativeMenuBar: Bool = false) {
        self.identity = identity
        self.statusBar = statusBar
        self.usesNativeMenuBar = usesNativeMenuBar
        statusItem = usesNativeMenuBar ? nil : statusBar.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        statusItem?.autosaveName = StatusItemTitle.autosaveName(identity: identity)
        if let button = statusItem?.button {
            button.target = self
            button.action = #selector(togglePanel)
            button.setAccessibilityIdentifier("menubar.status")
            appearanceObserver = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                // AppKit 快照会临时切换外观；同步比较值，不为绘制通知排入新任务。
                MainActor.assumeIsolated { self?.updateTitle() }
            }
        }
        panel.onEscape = { [weak self] in self?.closePanel() }
        panel.onOutsideClick = { [weak self] in self?.outsideClick() }
        let center = NotificationCenter.default
        if let button = statusItem?.button {
            button.postsFrameChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: button, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resizeAndAnchor() }
            })
        }
        observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: nil, queue: .main) { [weak self] notification in
            let movedWindow = notification.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, movedWindow === self.statusButton?.window else { return }
                self.resizeAndAnchor()
            }
        })
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didChangeScreenNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resizeAndAnchor() }
            })
        }
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.outsideClick() }
        })
        observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            // 等系统完成 key 窗口切换，原生菜单仍归属于浮窗。
            Task { @MainActor in
                guard let self, !self.panel.isKeyWindow, !self.belongsToPanel(NSApp.keyWindow) else { return }
                self.outsideClick()
            }
        })
        contrastObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateTitle()
                self?.statusButton?.needsDisplay = true
            }
        }
    }

    /// 只装配一次，保留 SwiftUI 视图身份和备注编辑状态。
    func setContent<Content: View>(_ content: Content) {
        guard container == nil else { return }
        let container = StatusPanelContainer(content: AnyView(content))
        self.container = container
        panel.contentViewController = container
        container.onSizeChange = { [weak self] in self?.resizeAndAnchor() }
    }

    func render(_ presentation: MenuBarPresentation) {
        self.presentation = presentation
        if state.menuBarPresentation != presentation { state.menuBarPresentation = presentation }
        updateTitle()
    }

    func openPanel() {
        nativePanel?.orderOut(nil)
        state.open()
        panel.allowsInput = true
        showPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func presentReminder(_ prompt: ReminderPrompt) {
        // 用户已经在日常浮窗中操作时，不叠加第二个窗口。
        guard !nativePanelVisible else { return }
        guard state.present(prompt) else { return }
        // 已经由用户获取的焦点保持原样；新显示的提醒不能成为 key。
        if !panel.isKeyWindow { panel.allowsInput = false }
        showPanel()
    }

    func dismissReminder(_ id: UUID) {
        state.dismissReminder(id)
        if state.mode == .hidden { hidePanel() }
    }

    /// 通知按钮已经表达输入意图；直接展开输入，不再回报一次相同动作。
    func beginNextFirstTask(_ prompt: ReminderPrompt) {
        state.beginNextFirstTask(prompt)
        showPanel()
        panel.requestInput()
    }

    func closePanel() {
        let id = state.visiblePrompt?.id
        state.hide()
        hidePanel()
        nativePanel?.orderOut(nil)
        if let id { onReminderAction?(id, .dismiss) }
    }

    /// 计时动作已由原按钮成功提交，调用方只能消费回报，不能再次 start/end。
    func reportReminderAction(_ action: ReminderAction) {
        guard let id = state.prompt?.id else { return }
        switch action {
        case .writeNextFirstTask:
            state.editNextFirstTask()
            panel.requestInput()
            onReminderAction?(id, action)
        case .saveNextFirstTask:
            // 保存属于集成方；成功后调用 dismissReminder，失败仍显示输入和统一错误。
            onReminderAction?(id, action)
        default:
            dismissReminder(id)
            onReminderAction?(id, action)
        }
    }

    func stop() {
        removeClickMonitors()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        appearanceObserver?.invalidate()
        appearanceObserver = nil
        if let contrastObserver { NSWorkspace.shared.notificationCenter.removeObserver(contrastObserver) }
        contrastObserver = nil
        panel.orderOut(nil)
        if let statusItem { statusBar.removeStatusItem(statusItem) }
    }

    func attachNativePanel(_ window: NSWindow) { nativePanel = window }

    func nativePanelDidOpen() {
        hidePanel()
        state.open()
    }

    func nativePanelDidClose() {
        if state.mode == .ordinary { state.hide() }
    }

    private static func statusButton(in view: NSView) -> NSStatusBarButton? {
        if let button = view as? NSStatusBarButton { return button }
        return view.subviews.lazy.compactMap { statusButton(in: $0) }.first
    }

    @objc private func togglePanel() {
        if state.mode == .hidden { openPanel() } else { closePanel() }
    }

    private func showPanel() {
        statusButton?.window?.contentView?.layoutSubtreeIfNeeded()
        resizeAndAnchor()
        panel.orderFrontRegardless()
        installClickMonitors()
        updateTitle()
    }

    private func hidePanel() {
        panel.orderOut(nil)
        panel.allowsInput = false
        removeClickMonitors()
        updateTitle()
    }

    private func updateTitle() {
        guard !usesNativeMenuBar, !updatingTitle, let presentation, let button = statusButton else { return }
        updatingTitle = true
        defer { updatingTitle = false }
        let highlighted = state.mode != .hidden
        if button.isHighlighted != highlighted { button.highlight(highlighted) }
        button.effectiveAppearance.performAsCurrentDrawingAppearance {
            let title = StatusItemTitle.make(presentation, identity: identity, highlighted: highlighted)
            let alternateTitle = StatusItemTitle.make(presentation, identity: identity, highlighted: true)
            if !button.attributedTitle.isEqual(to: title) { button.attributedTitle = title }
            if !button.attributedAlternateTitle.isEqual(to: alternateTitle) { button.attributedAlternateTitle = alternateTitle }
        }
        let label = StatusItemTitle.accessibilityLabel(presentation, identity: identity)
        if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
        if button.toolTip != presentation.accessibilityText { button.toolTip = presentation.accessibilityText }
    }

    private func resizeAndAnchor() {
        guard !resizing, let container, let button = statusButton, let window = button.window,
              let screen = window.screen else { return }
        resizing = true
        defer { resizing = false }
        let available = screen.visibleFrame
        let size = container.hosting.sizeThatFits(in: NSSize(width: 360, height: max(100, available.height - 8)))
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = Self.anchoredFrame(contentSize: size, anchor: anchor, visibleFrame: available)
        let inset = StatusPanelContainer.drawingInset
        let frame = visible.insetBy(dx: -inset, dy: -inset)
        if panel.frame != frame {
            panel.setFrame(frame, display: panel.isVisible)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.invalidateShadow()
        }
    }

    static func anchoredFrame(contentSize: NSSize, anchor: NSRect, visibleFrame: NSRect) -> NSRect {
        let width = min(max(1, ceil(contentSize.width)), visibleFrame.width)
        let height = min(max(1, ceil(contentSize.height)), visibleFrame.height)
        let x = min(max(anchor.midX - width / 2, visibleFrame.minX), visibleFrame.maxX - width)
        let top = min(anchor.minY - 4, visibleFrame.maxY)
        let y = max(visibleFrame.minY, top - height)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func outsideClick() {
        if state.dismissesOnOutsideClick { closePanel() }
    }

    private func installClickMonitors() {
        guard localClicks == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localClicks = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.belongsToPanel(event.window) && event.window !== self.statusButton?.window {
                    self.outsideClick()
                }
            }
            return event
        }
        // 全局仅订阅鼠标按下以收起普通浮窗；不读取键盘或点击位置。
        globalClicks = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            MainActor.assumeIsolated { self?.outsideClick() }
        }
    }

    private func belongsToPanel(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        if window === panel { return true }
        // 原生分类菜单和弹出控件拥有独立窗口，点击它们仍属于浮窗交互。
        if window.level >= .popUpMenu { return true }
        return belongsToPanel(window.parent) || belongsToPanel(window.sheetParent)
    }

    private func removeClickMonitors() {
        if let localClicks { NSEvent.removeMonitor(localClicks) }
        if let globalClicks { NSEvent.removeMonitor(globalClicks) }
        localClicks = nil
        globalClicks = nil
    }
}
