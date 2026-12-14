/**
 * [INPUT]: 依赖 L10n、AppKit 非激活面板、SwiftUI 原生玻璃、AppIdentity 名称和 FocusDesign 圆角。
 * [OUTPUT]: 提供非激活输入、关闭回调与仪式、提醒、庆祝共用的单层玻璃宿主。
 * [POS]: 正文、玻璃与窗口同尺寸。原生内容层按玻璃轮廓裁切，系统据此绘制圆角阴影。
 *        裁切保持激活前后的窗口轮廓，不改系统框架视图；圆角外的点击不请求输入。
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
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)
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
        title = L10n.text("\(AppIdentity.current.displayName) 浮窗", "\(AppIdentity.current.displayName) Panel")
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
    fileprivate static let outline = RoundedRectangle(cornerRadius: FocusDesign.PanelSpace.cornerRadius, style: .continuous)
    let hosting: NSHostingController<AnyView>
    var onSizeChange: (() -> Void)?

    init(content: AnyView) {
        hosting = NSHostingController(rootView: Self.surface(content))
        super.init(nibName: nil, bundle: nil)
        hosting.sizingOptions = [.preferredContentSize]
        // 菜单栏宿主不导入工作台标题栏或工具栏。
        hosting.sceneBridgingOptions = []
    }

    required init?(coder: NSCoder) { nil }

    /// 内容替换仍经过同一外壳，重播小卡不能丢掉玻璃。
    func setContent(_ content: AnyView) {
        hosting.rootView = Self.surface(content)
    }

    private static func surface(_ content: AnyView) -> AnyView {
        AnyView(content
            .glassEffect(.regular, in: outline)
            .environment(\.appearsActive, true))
    }

    override func loadView() {
        let canvas = StatusPanelCanvas()
        addChild(hosting)
        canvas.addSubview(hosting.view)
        // glassEffect 只定义材质形状。激活后的原生绘制仍须遵守同一轮廓。
        hosting.view.wantsLayer = true
        hosting.view.layer?.cornerRadius = FocusDesign.PanelSpace.cornerRadius
        hosting.view.layer?.cornerCurve = .continuous
        hosting.view.layer?.masksToBounds = true
        hosting.view.clipsToBounds = true
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: canvas.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: canvas.bottomAnchor)
        ])
        view = canvas
    }

    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        super.preferredContentSizeDidChange(for: viewController)
        onSizeChange?()
    }
}

/// 容器不绘制颜色；命中轮廓与玻璃、内容层一致。
private final class StatusPanelCanvas: NSView {
    override var isOpaque: Bool { false }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let outline = StatusPanelContainer.outline.path(in: bounds)
        return outline.contains(local) ? super.hitTest(point) : nil
    }
}
