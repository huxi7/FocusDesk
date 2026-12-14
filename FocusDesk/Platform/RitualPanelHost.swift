/**
 * [INPUT]: 依赖 L10n、StatusPanel 的非激活面板与共享玻璃宿主、StatusItemController 的锚定算法、
 *          RitualPanelState 的事实，以及 RitualPanel 的内容。状态项位置与让位条件由两个闭包注入。
 * [OUTPUT]: 实现 RitualPresenting，并提供真实宿主试播；试播结束通知装配根恢复真实求值。
 * [POS]: 仪式面板的窗口宿主，独立于提醒浮窗的面板实例。只面向闭包与协议，不认识状态项控制器的实例。
 *        沿用主浮窗的全尺寸窗口与 SwiftUI 玻璃；正文边界就是窗口边界。
 *        共用提醒、庆祝的原生圆角裁切与系统外投影，不叠加 AppKit 玻璃或透明外框。
 *        面板以非激活方式出现，点击面板内才成为 key，点击面板外不收起。关闭、Esc 与主按钮走同一条收束路径。
 *        面板没有输入，只收束当天。日常浮窗或提醒浮窗可见时先让位。
 *        试播暂停真实事实；关闭只清除试播，不调用保存回调。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

@MainActor
final class RitualPanelHost: RitualPresenting {
    /// 没有状态项位置时，面板距屏幕右缘的留白。
    static let cornerMargin: CGFloat = 8

    let state = RitualPanelState()
    let panel = StatusPanel()
    var onCompleteRitual: ((CalendarDay) -> Bool)?
    var onPreviewEnd: (() -> Void)?
    private(set) var isPreviewing = false
    private var suspendedSummary: RitualSummary?
    private var suspendedWasVisible = false

    /// 面板正在屏幕上。让位期间为 false，事实仍在。
    var isVisible: Bool { panel.isVisible }
    /// 当前持有的统计日；让位期间仍然持有。
    var day: CalendarDay? { state.day }

    private let anchor: () -> NSRect?
    private let isBlocked: () -> Bool
    private let visibleFrame: (NSRect?) -> NSRect
    private let container = StatusPanelContainer(content: AnyView(EmptyView()))
    private var observers: [NSObjectProtocol] = []
    private var resizing = false

    /// anchor 返回状态项按钮的屏幕位置，尚未上屏时为 nil。
    /// isBlocked 为真表示日常浮窗或提醒浮窗正在显示。
    /// visibleFrame 给出面板可用的屏幕区域；验收注入屏幕外的区域，面板不出现在用户眼前。
    init(anchor: @escaping () -> NSRect?, isBlocked: @escaping () -> Bool,
         visibleFrame: @escaping (NSRect?) -> NSRect = { RitualPanelHost.screenVisibleFrame(for: $0) }) {
        self.anchor = anchor
        self.isBlocked = isBlocked
        self.visibleFrame = visibleFrame
        panel.title = L10n.text("\(AppIdentity.current.displayName) 日结束仪式", "\(AppIdentity.current.displayName) Daily recap")
        panel.identifier = NSUserInterfaceItemIdentifier("ritual.panel")
        panel.contentViewController = container
        container.setContent(AnyView(RitualPanelRoot(state: state) { [weak self] in self?.completeRitual() }))
        container.onSizeChange = { [weak self] in self?.reposition() }
        // Esc 只在面板成为 key 之后送达。点击面板外不登记回调：不收起。
        panel.onEscape = { [weak self] in self?.completeRitual() }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        })
    }

    // MARK: - RitualPresenting

    func presentRitual(_ summary: RitualSummary) {
        guard !isPreviewing else { return }
        // 用户点击过面板、面板持有键盘时不让位。
        if isBlocked(), !panel.isKeyWindow {
            if panel.isVisible { hide() }
            return
        }
        let isNewDay = state.present(summary)
        // 同一统计日已经在屏：只更新事实，不重新定位，不改变焦点。
        guard isNewDay || !panel.isVisible else { return }
        show()
    }

    func dismissRitual() {
        guard !isPreviewing, state.summary != nil, !panel.isKeyWindow else { return }
        close()
    }

    /// 替换工作区后，试播结束也不能恢复旧工作区的仪式。
    func resetRitual() {
        suspendedSummary = nil
        suspendedWasVisible = false
        if !isPreviewing { close() }
    }

    // MARK: - 开发试播

    /// 复用同一窗口与定位；每次试播重建内容，进度环重新画起。
    func presentPreview(_ summary: RitualSummary) {
        if !isPreviewing {
            suspendedSummary = state.summary
            suspendedWasVisible = panel.isVisible
        }
        isPreviewing = true
        state.clear()
        state.present(summary)
        refreshPreviewVisibility()
    }

    /// 日常浮窗开合后由装配根调用。试播也遵循让位规则。
    func refreshPreviewVisibility() {
        guard isPreviewing else { return }
        if isBlocked(), !panel.isKeyWindow { hide() }
        else { show() }
    }

    /// 先撤下试播，再恢复真实事实，最后求值；回调呈现的新面板不会被旧收束路径收走。
    func finishPreview() {
        guard isPreviewing else { return }
        close()
        isPreviewing = false
        if let suspendedSummary { state.restore(suspendedSummary) }
        suspendedSummary = nil
        if suspendedWasVisible, state.summary != nil, !isBlocked() { show() }
        suspendedWasVisible = false
        onPreviewEnd?()
    }

    /// 移除观察者并收起面板。
    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        isPreviewing = false
        suspendedSummary = nil
        suspendedWasVisible = false
        close()
    }

    // MARK: - 收束

    /// 关闭按钮、Esc、回车与主按钮的共同出口：关闭即完成。
    /// 保存失败时面板保留，错误由控制器统一呈现。
    func completeRitual() {
        if isPreviewing { finishPreview(); return }
        guard let day = state.day else { return }
        if let onCompleteRitual, !onCompleteRitual(day) { return }
        // 回调期间调用方已经换成另一个统计日时，保留新的一天。
        guard state.day == day else { return }
        close()
    }

    // MARK: - 窗口

    private func show() {
        // 新出现的面板不能成为 key；用户点击面板后由 StatusPanel 放开键盘。已经取得的焦点保持原样。
        if !panel.isKeyWindow { panel.allowsInput = false }
        container.view.layoutSubtreeIfNeeded()
        reposition()
        panel.orderFrontRegardless()
    }

    /// 撤下窗口，保留事实。
    private func hide() {
        panel.orderOut(nil)
        panel.allowsInput = false
    }

    private func close() {
        hide()
        state.clear()
    }

    private func reposition() {
        guard !resizing, state.summary != nil else { return }
        resizing = true
        defer { resizing = false }
        let anchor = anchor()
        let available = visibleFrame(anchor)
        let size = container.hosting.sizeThatFits(in: NSSize(width: RitualPanel.width, height: max(100, available.height - 8)))
        let frame = Self.frame(contentSize: size, anchor: anchor, visibleFrame: available)
        if panel.frame != frame {
            panel.setFrame(frame, display: panel.isVisible)
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.invalidateShadow()
        }
    }

    // MARK: - 定位

    /// 玻璃可见区域的位置。有状态项位置时锚在其下方；没有时落在可见区域的右上角。
    static func frame(contentSize: NSSize, anchor: NSRect?, visibleFrame: NSRect) -> NSRect {
        if let anchor {
            return StatusItemController.anchoredFrame(contentSize: contentSize, anchor: anchor, visibleFrame: visibleFrame)
        }
        let corner = NSRect(x: visibleFrame.maxX, y: visibleFrame.maxY, width: 0, height: 0)
        return StatusItemController.anchoredFrame(contentSize: contentSize, anchor: corner,
                                                  visibleFrame: visibleFrame.insetBy(dx: cornerMargin, dy: 0))
    }

    /// 状态项所在屏幕的可见区域；没有状态项位置时取主屏幕。
    static func screenVisibleFrame(for anchor: NSRect?) -> NSRect {
        let anchored = anchor.flatMap { rect in NSScreen.screens.first { $0.frame.intersects(rect) } }
        return (anchored ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
    }
}

// MARK: - 状态到内容的桥

/// 把可观察状态接到不认识宿主的 RitualPanel 上。没有事实时不画任何内容。
private struct RitualPanelRoot: View {
    let state: RitualPanelState
    let complete: () -> Void

    var body: some View {
        if let summary = state.summary {
            // 换日或再次试播时重建内容，进度环重新画起。
            RitualPanel(summary: summary, complete: complete).id(state.presentationID)
        }
    }
}
