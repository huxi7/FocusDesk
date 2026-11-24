/**
 * [INPUT]: 依赖系统菜单栏按钮、MenuBarExtra 窗口、共享圆角玻璃提醒宿主与 GoalRing 的脉冲帧数。
 * [OUTPUT]: 实现 StatusPresenting 与 GoalPulsePresenting；发布菜单栏值与脉冲帧，主动提醒保持非激活。
 *           向其他浮窗宿主公开状态项的屏幕位置与浮窗可见性变化。
 * [POS]: 正式装配不创建第二个状态项。独立测试可创建自己的状态项和宿主。
 *        脉冲独立于呈现值。浮窗关闭根据提醒种类回报稍后或结束。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

@MainActor
final class StatusItemController: NSObject, StatusPresenting, GoalPulsePresenting {
    /// 一次达成脉冲的总时长。
    static let pulseDuration: Duration = .seconds(2)
    let state = StatusPanelState()
    let panel = StatusPanel()
    let statusItem: NSStatusItem?
    var onReminderAction: ((UUID, ReminderAction) -> Void)?
    /// 日常浮窗或提醒浮窗的可见性变化。仪式面板据此让位与恢复，不与它们叠放。
    var onPanelVisibilityChange: (() -> Void)?
    /// 日常浮窗或提醒浮窗正在显示。
    var isPanelVisible: Bool { nativePanel?.isVisible == true || panel.isVisible }
    /// 状态项在屏幕上的位置；其他浮窗宿主据此锚定。位置不可信时为 nil，调用方退到屏幕右上角。
    /// 实测 macOS 27.2：MenuBarExtra 的状态项不由本进程的窗口承载，按钮窗口的位置不在菜单栏内。
    /// 因此系统菜单栏装配下先核对按钮确实位于菜单栏，否则取日常浮窗上次出现的位置：它由系统锚在状态项下方。
    var statusButtonScreenFrame: NSRect? {
        if let button = statusButton, let window = button.window {
            let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
            if !usesNativeMenuBar || Self.liesInMenuBar(frame, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) }) {
                return frame
            }
        }
        guard let nativePanel else { return nil }
        return Self.anchor(abovePanel: nativePanel.frame, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
    }

    /// 浮窗上缘与菜单栏下缘的最大距离。超过它说明浮窗不在状态项下方。
    static let panelAnchorTolerance: CGFloat = 16

    /// 状态项位于某块屏幕的菜单栏内：中心在屏幕范围内，且不低于可见区域的上缘。
    static func liesInMenuBar(_ frame: NSRect, screens: [(frame: NSRect, visibleFrame: NSRect)]) -> Bool {
        guard !frame.isEmpty else { return false }
        let center = NSPoint(x: frame.midX, y: frame.midY)
        return screens.contains { $0.frame.contains(center) && $0.frame.maxY > $0.visibleFrame.maxY && center.y >= $0.visibleFrame.maxY }
    }

    /// 由日常浮窗的位置反推状态项的锚点：水平居中，上缘留出 anchoredFrame 使用的 4 点间隙。
    /// 浮窗上缘不贴近菜单栏下缘时返回 nil。
    static func anchor(abovePanel panel: NSRect, screens: [(frame: NSRect, visibleFrame: NSRect)]) -> NSRect? {
        guard !panel.isEmpty, let screen = screens.first(where: { $0.frame.contains(NSPoint(x: panel.midX, y: panel.midY)) }),
              abs(screen.visibleFrame.maxY - panel.maxY) <= panelAnchorTolerance else { return nil }
        return NSRect(x: panel.midX, y: panel.maxY + 4, width: 0, height: 0)
    }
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
    private var localClicks: Any?
    private var globalClicks: Any?
    private var observers: [NSObjectProtocol] = []
    private var appearanceObserver: NSKeyValueObservation?
    private var contrastObserver: NSObjectProtocol?
    private var resizing = false
    private var updatingTitle = false
    private let pulseDuration: Duration
    private let reducesMotion: () -> Bool
    private var pulseTask: Task<Void, Never>?
    private var goalAccessibilityValue: String?

    init(identity: AppIdentity = .current, statusBar: NSStatusBar = .system, usesNativeMenuBar: Bool = false,
         pulseDuration: Duration = StatusItemController.pulseDuration,
         reducesMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.identity = identity
        self.statusBar = statusBar
        self.usesNativeMenuBar = usesNativeMenuBar
        self.pulseDuration = pulseDuration
        self.reducesMotion = reducesMotion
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
        if state.menuBarPresentation != presentation { state.menuBarPresentation = presentation }
        updateTitle()
    }

    /// 重复调用从第 0 帧重新开始。“减少动态效果”开启时只保持静态强调帧。
    func pulseGoalAchieved() {
        pulseTask?.cancel()
        let frames = reducesMotion() ? [GoalRing.staticPulseFrame]
            : (0..<GoalRing.pulseBeatCount).flatMap { _ in Array(0..<GoalRing.pulseFrameCount) }
        let hold = pulseDuration / frames.count
        showPulseFrame(frames[0])
        pulseTask = Task { [weak self] in
            for next in frames.dropFirst().map(Optional.some) + [nil] {
                // 被新的脉冲或 stop 取消后不再写帧，避免两个序列交错。
                guard (try? await Task.sleep(for: hold)) != nil, !Task.isCancelled else { return }
                self?.showPulseFrame(next)
            }
        }
    }

    private func showPulseFrame(_ frame: Int?) {
        state.goalPulseFrame = frame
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

    @discardableResult
    func presentReminder(_ prompt: ReminderPrompt) -> Bool {
        // 用户已经在日常浮窗中操作时，不叠加第二个窗口。
        guard !nativePanelVisible else { return false }
        guard state.present(prompt) else { return true }
        // 已经由用户获取的焦点保持原样；新显示的提醒不能成为 key。
        if !panel.isKeyWindow { panel.allowsInput = false }
        showPanel()
        return true
    }

    func dismissReminder(_ id: UUID) {
        state.dismissReminder(id)
        if state.mode == .hidden { hidePanel() }
    }

    func closePanel() {
        let prompt = state.visiblePrompt
        state.hide()
        hidePanel()
        nativePanel?.orderOut(nil)
        if let prompt { onReminderAction?(prompt.id, prompt.closeAction) }
    }

    /// 计时动作已由原按钮成功提交，调用方只能消费回报，不能再次 start/end。
    func reportReminderAction(_ action: ReminderAction) {
        guard let id = state.prompt?.id else { return }
        dismissReminder(id)
        onReminderAction?(id, action)
    }

    func stop() {
        pulseTask?.cancel()
        pulseTask = nil
        state.goalPulseFrame = nil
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
        onPanelVisibilityChange?()
    }

    func nativePanelDidClose() {
        if state.mode == .ordinary { state.hide() }
        // 系统在回调之后才撤下窗口；下一轮主循环再通知，读到的可见性才是关闭后的值。
        Task { @MainActor [weak self] in self?.onPanelVisibilityChange?() }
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
        onPanelVisibilityChange?()
    }

    private func hidePanel() {
        let wasVisible = panel.isVisible
        panel.orderOut(nil)
        panel.allowsInput = false
        removeClickMonitors()
        updateTitle()
        if wasVisible { onPanelVisibilityChange?() }
    }

    private func updateTitle() {
        guard !usesNativeMenuBar, !updatingTitle,
              let presentation = state.menuBarPresentation, let button = statusButton else { return }
        updatingTitle = true
        defer { updatingTitle = false }
        let highlighted = state.mode != .hidden
        if button.isHighlighted != highlighted { button.highlight(highlighted) }
        button.effectiveAppearance.performAsCurrentDrawingAppearance {
            let frame = state.goalPulseFrame
            let title = StatusItemTitle.make(presentation, identity: identity, highlighted: highlighted, pulseFrame: frame)
            let alternateTitle = StatusItemTitle.make(presentation, identity: identity, highlighted: true, pulseFrame: frame)
            if !button.attributedTitle.isEqual(to: title) { button.attributedTitle = title }
            if !button.attributedAlternateTitle.isEqual(to: alternateTitle) { button.attributedAlternateTitle = alternateTitle }
        }
        let label = StatusItemTitle.accessibilityLabel(presentation, identity: identity)
        if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
        if button.toolTip != presentation.accessibilityText { button.toolTip = presentation.accessibilityText }
        let value = presentation.goalProgress.map(GoalRing.accessibilityValue(progress:))
        if goalAccessibilityValue != value {
            goalAccessibilityValue = value
            button.setAccessibilityValue(value)
        }
    }

    private func resizeAndAnchor() {
        guard !resizing, let container, let button = statusButton, let window = button.window,
              let screen = window.screen else { return }
        resizing = true
        defer { resizing = false }
        let available = screen.visibleFrame
        let size = container.hosting.sizeThatFits(in: NSSize(width: 360, height: max(100, available.height - 8)))
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let frame = Self.anchoredFrame(contentSize: size, anchor: anchor, visibleFrame: available)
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
