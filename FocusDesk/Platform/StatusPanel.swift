/**
 * [INPUT]: 依赖 AppKit 非激活面板、SwiftUI 宿主、AppIdentity 名称和 FocusDesign 圆角。
 * [OUTPUT]: 提供非激活输入、关闭回调、液态玻璃与独立的透明绘制余量。
 * [POS]: 玻璃可见区域与窗口矩形分离。只有正文裁切，系统独占玻璃合成与阴影。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

final class StatusPanel: NSPanel {
    var allowsInput = false
    var onEscape: (() -> Void)?
    var onOutsideClick: (() -> Void)?
    override var canBecomeKey: Bool { allowsInput }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .utilityWindow
        isMovable = false
        title = "\(AppIdentity.current.displayName) 浮窗"
        identifier = NSUserInterfaceItemIdentifier("menubar.panel")
    }

    func requestInput() {
        allowsInput = true
        makeKeyAndOrderFront(nil)
    }

    override func sendEvent(_ event: NSEvent) {
        // 只检查本窗口的事件种类；不读取或保存输入内容。
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            if contentView?.hitTest(event.locationInWindow) == nil {
                onOutsideClick?()
                return
            }
            if event.type == .leftMouseDown { requestInput() }
        }
        if event.type == .keyDown && event.keyCode == 53 {
            onEscape?()
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

final class StatusPanelContainer: NSViewController {
    /// NSNextStepFrame 会按窗口矩形裁切。留出玻璃外缘的合成区域。
    static let drawingInset: CGFloat = 16
    let hosting: NSHostingController<AnyView>
    let glass = NSGlassEffectView()
    var onSizeChange: (() -> Void)?

    init(content: AnyView) {
        hosting = NSHostingController(rootView: content)
        super.init(nibName: nil, bundle: nil)
        hosting.sizingOptions = [.preferredContentSize]
        // 菜单栏宿主不导入工作台标题栏或工具栏。
        hosting.sceneBridgingOptions = []
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let canvas = StatusPanelCanvas(glass: glass)
        glass.style = .regular
        glass.cornerRadius = FocusDesign.PanelSpace.cornerRadius
        // 不裁切玻璃 backing；折射和高光由系统在透明画布内合成。
        addChild(hosting)
        glass.contentView = hosting.view
        hosting.view.wantsLayer = true
        hosting.view.layer?.cornerRadius = FocusDesign.PanelSpace.cornerRadius
        hosting.view.layer?.cornerCurve = .continuous
        hosting.view.layer?.masksToBounds = true
        hosting.view.clipsToBounds = true
        glass.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: canvas.leadingAnchor, constant: Self.drawingInset),
            glass.trailingAnchor.constraint(equalTo: canvas.trailingAnchor, constant: -Self.drawingInset),
            glass.topAnchor.constraint(equalTo: canvas.topAnchor, constant: Self.drawingInset),
            glass.bottomAnchor.constraint(equalTo: canvas.bottomAnchor, constant: -Self.drawingInset)
        ])
        view = canvas
    }

    static func windowSize(for contentSize: NSSize) -> NSSize {
        NSSize(width: contentSize.width + drawingInset * 2, height: contentSize.height + drawingInset * 2)
    }

    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        super.preferredContentSizeDidChange(for: viewController)
        onSizeChange?()
    }
}

/// 画布不绘制颜色，不占用玻璃外围透明区域的点击。
private final class StatusPanelCanvas: NSView {
    let glass: NSGlassEffectView
    override var isOpaque: Bool { false }

    init(glass: NSGlassEffectView) {
        self.glass = glass
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(glass)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let outline = CGPath(roundedRect: glass.frame, cornerWidth: glass.cornerRadius,
                             cornerHeight: glass.cornerRadius, transform: nil)
        return outline.contains(local) ? super.hitTest(point) : nil
    }
}
