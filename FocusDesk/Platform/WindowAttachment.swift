/**
 * [INPUT]: 依赖 NSView 所属窗口及调用方的窗口配置闭包。
 * [OUTPUT]: 提供 WindowAttachment 与不延长窗口生命周期的 WindowReference。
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
