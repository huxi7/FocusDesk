/**
 * [INPUT]: 依赖提醒呈现契约、AppIdentity 与 AppKit 系统颜色和字体。
 * [OUTPUT]: 提供状态项属性文字、小尺寸提示圆点、辅助功能标签与稳定恢复名称。
 * [POS]: 只格式化外壳；提醒等级和正文由调用方决定。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit

enum StatusItemTitle {
    static func make(_ presentation: MenuBarPresentation, identity: AppIdentity,
                     highlighted: Bool = false) -> NSAttributedString {
        let prefix = identity == .production ? "" : "Dev · "
        let dot = presentation.style == .dot && presentation.severity != .normal ? "● " : ""
        let title = NSMutableAttributedString(string: prefix + dot + presentation.text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: highlighted ? NSColor.selectedMenuItemTextColor : NSColor.labelColor
        ])
        let color: NSColor
        switch presentation.severity {
        case .normal: return title
        case .attention: color = .systemOrange
        case .critical: color = .systemRed
        }
        // ---- 高亮由系统保证对比度；圆点仍保留等级颜色 ----
        if presentation.style == .dot {
            title.addAttributes([
                .foregroundColor: color,
                .font: NSFont.systemFont(ofSize: 8, weight: .medium),
                .baselineOffset: 2
            ], range: NSRange(location: (prefix as NSString).length, length: 1))
        } else if !highlighted {
            let start = (prefix as NSString).length
            title.addAttribute(.foregroundColor, value: color, range: NSRange(location: start, length: title.length - start))
        }
        return title
    }

    static func accessibilityLabel(_ presentation: MenuBarPresentation, identity: AppIdentity) -> String {
        let text = presentation.accessibilityText
        return text.hasPrefix(identity.displayName) ? text : "\(identity.displayName)，\(text)"
    }

    static func autosaveName(identity: AppIdentity) -> String { "\(identity.rawValue).status-item" }
}
