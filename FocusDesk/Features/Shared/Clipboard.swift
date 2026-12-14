/**
 * [INPUT]: AppKit 的 NSPasteboard 和待复制的纯文本。
 * [OUTPUT]: Clipboard.copy 返回系统写入结果。
 * [POS]: 记录摘要与反馈邮箱共用的剪贴板入口。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit

@MainActor enum Clipboard {
    static func copy(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
