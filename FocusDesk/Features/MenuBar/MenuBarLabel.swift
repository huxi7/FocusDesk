/**
 * [INPUT]: 依赖控制器、AppIdentity 与 TimeMath 的时长和统计日总量。
 * [OUTPUT]: 提供系统菜单栏标签与悬停原因；显示偏好与提示等级，开发版带 Dev 前缀。
 * [POS]: 读取提醒引擎的呈现值；未装配引擎时使用计时状态快照。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct MenuBarLabel: View {
    let controller: SessionController
    let now: Date
    var presentation: MenuBarPresentation? = nil

    var body: some View {
        let presentation = presentation ?? LegacyMenuBarPresentation.make(controller: controller, now: now)
        label(presentation)
            .monospacedDigit()
            .help(presentation.accessibilityText)
            .accessibilityLabel(presentation.accessibilityText)
            .accessibilityIdentifier("menubar.status")
    }

    private func label(_ presentation: MenuBarPresentation) -> Text {
        let prefix = Text(AppIdentity.current == .production ? "" : "Dev · ")
        let color: Color = switch presentation.severity {
        case .normal: .primary
        case .attention: .orange
        case .critical: .red
        }
        let title = Text(presentation.text)
        if presentation.severity == .normal { return Text("\(prefix)\(title)") }
        if presentation.style == .dot && presentation.severity != .normal {
            let dot = Text("● ").font(.system(size: 8)).foregroundColor(color).baselineOffset(2)
            return Text("\(prefix)\(dot)\(title)")
        }
        return Text("\(prefix)\(title.foregroundColor(color))")
    }

}

/// 引擎装配前的常色兼容逻辑；不推断提醒等级。
@MainActor
enum LegacyMenuBarPresentation {
    static func make(controller: SessionController, now: Date) -> MenuBarPresentation {
        MenuBarPresentation(text: labelText(controller: controller, now: now), severity: .normal,
                            style: .coloredText, accessibilityText: accessibilityText(controller: controller, now: now))
    }

    private static func labelText(controller: SessionController, now: Date) -> String {
        if controller.isRecovering { return "待确认" }
        if let session = controller.currentSession {
            let title = session.title.components(separatedBy: .newlines).joined(separator: " ")
            let shortTitle = String(title.prefix(10)) + (title.count > 10 ? "…" : "")
            let duration = TimeMath.clockDuration(TimeMath.duration(of: session, at: now))
            let prefix = session.status == .paused ? "暂停 · " : ""
            return "\(prefix)\(shortTitle) \(duration)"
        }
        let total = TimeMath.summary(snapshot: controller.snapshot, on: now, now: now).total
        return total > 0 ? "今日 \(TimeMath.formatDuration(total))" : "FocusDesk"
    }

    private static func accessibilityText(controller: SessionController, now: Date) -> String {
        let name = AppIdentity.current.displayName
        if controller.isRecovering { return "\(name)，有时间待确认" }
        guard let session = controller.currentSession else { return "\(name)，未开始专注" }
        return "\(name)，\(session.title)，\(FocusPresentation.status(session.status))，累计 \(TimeMath.formatDuration(TimeMath.duration(of: session, at: now)))"
    }
}
