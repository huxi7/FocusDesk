/**
 * [INPUT]: L10n、依赖提醒呈现契约、AppIdentity、GoalRing 的目标环附件与 AppKit 系统颜色和字体。
 * [OUTPUT]: 提供状态项属性文字、目标环、小尺寸提示圆点、辅助功能标签与稳定恢复名称。
 * [POS]: 只格式化外壳；提醒等级、正文与目标进度由调用方决定。
 *        目标环位于开发前缀之后。脉冲由 GoalRing 统一取强调色，高亮态增加对比描边。
 *        圆点样式的提示色由目标环承担；没有目标环才画圆点。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit

@MainActor
enum StatusItemTitle {
    static func make(_ presentation: MenuBarPresentation, identity: AppIdentity,
                     highlighted: Bool = false, pulseFrame: Int? = nil) -> NSAttributedString {
        let prefix = identity == .production ? "" : "Dev · "
        let alerts = presentation.severity != .normal
        let hasDot = presentation.style == .dot && alerts && presentation.goalProgress == nil
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: highlighted ? NSColor.selectedMenuItemTextColor : NSColor.labelColor
        ]
        let title = NSMutableAttributedString(string: prefix + (hasDot ? "● " : "") + presentation.text,
                                              attributes: attributes)
        var bodyStart = (prefix as NSString).length
        // ---- 目标环：附件不随文字着色，显式取正文色、高亮色或提示色 ----
        if let progress = presentation.goalProgress {
            let tint = GoalRing.alertTint(for: presentation) ?? (highlighted ? .highlighted : .label)
            let ring = NSMutableAttributedString(attachment: GoalRing.attachment(progress: progress, tint: tint,
                                                                                 pulseFrame: pulseFrame, highlighted: highlighted))
            ring.append(NSAttributedString(string: " "))
            ring.addAttributes(attributes, range: NSRange(location: 0, length: ring.length))
            title.insert(ring, at: bodyStart)
            bodyStart += ring.length
        }
        let color: NSColor
        switch presentation.severity {
        case .normal: return title
        case .attention: color = .systemOrange
        case .critical: color = .systemRed
        }
        // ---- 高亮由系统保证对比度；圆点仍保留等级颜色 ----
        if hasDot {
            title.addAttributes([
                .foregroundColor: color,
                .font: NSFont.systemFont(ofSize: 8, weight: .medium),
                .baselineOffset: 2
            ], range: NSRange(location: bodyStart, length: 1))
        } else if presentation.style == .coloredText && !highlighted {
            title.addAttribute(.foregroundColor, value: color, range: NSRange(location: bodyStart, length: title.length - bodyStart))
        }
        return title
    }

    static func accessibilityLabel(_ presentation: MenuBarPresentation, identity: AppIdentity) -> String {
        let text = presentation.accessibilityText
        return text.hasPrefix(identity.displayName) ? text : identity.displayName + L10n.text("，", ", ") + text
    }

    static func autosaveName(identity: AppIdentity) -> String { "\(identity.rawValue).status-item" }
}
