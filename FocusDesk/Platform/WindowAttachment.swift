/**
 * [INPUT]: 依赖 NSView 所属窗口及调用方的窗口配置闭包。
 * [OUTPUT]: 提供窗口附着与弱引用；侧栏使用保留原生按钮的约束动画。
 * [POS]: 将原生窗口能力限定在所属视图；不查找或修改全局 keyWindow。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

@MainActor
final class WindowReference {
    weak var window: NSWindow?
}

struct WindowAttachment: NSViewRepresentable {
    let attach: (NSWindow) -> Void

    static func keepSidebarInsideWindow(_ window: NSWindow) {
        // ---- 原生侧栏动画 ----
        // 等待 SwiftUI 装配分栏；约束动画保留标题区的原生按钮。
        Task { @MainActor [weak window] in
            guard let content = window?.contentView,
                  let split = splitView(in: content),
                  let controller = split.delegate as? NSSplitViewController,
                  let sidebar = controller.splitViewItems.first(where: { $0.behavior == .sidebar }) else { return }
            sidebar.collapseBehavior = .useConstraints
        }
    }

    private static func splitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        return view.subviews.lazy.compactMap { splitView(in: $0) }.first
    }

    func makeNSView(context: Context) -> AttachmentView {
        AttachmentView(attach: attach)
    }

    func updateNSView(_ view: AttachmentView, context: Context) {
        view.attach = attach
        if let window = view.window { attach(window) }
    }

    final class AttachmentView: NSView {
        var attach: (NSWindow) -> Void

        init(attach: @escaping (NSWindow) -> Void) {
            self.attach = attach
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { attach(window) }
        }
    }
}
