/**
 * [INPUT]: 依赖 L10n 的中英文文案、控制器、AppIdentity、TimeMath 的时长和统计日总量，以及 GoalRing 的目标环图像。
 * [OUTPUT]: 提供系统菜单栏标签与悬停原因；显示目标环、显示偏好与提示等级，开发版带 Dev 前缀。
 * [POS]: 读取提醒引擎的呈现值；未装配引擎时使用计时状态快照。
 *        标签随语言、呈现值、时刻、脉冲帧刷新。脉冲只替换目标环图像。
 *        MenuBarExtra 只取标签里的第一张图像和第一段文字，分别交给系统按钮的图像与纯文字标题。
 *        因此目标环是独立图像，排在整段文字之前；行内图像在纯文字标题里只剩占位符。
 *        脉冲保留 GoalRing 的系统强调色，高亮时增加对比描边；圆点样式的提示色由目标环承担。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct MenuBarLabel: View {
    let controller: SessionController
    let now: Date
    var presentation: MenuBarPresentation? = nil
    /// 达成脉冲的当前帧；常态为 nil。
    var pulseFrame: Int? = nil
    /// 系统浮窗已展开。脉冲据此增加对比描边，常态模板仍由系统着色。
    var highlighted = false
    var identity: AppIdentity = .current

    var body: some View {
        let presentation = presentation ?? LegacyMenuBarPresentation.make(controller: controller, now: now)
        content(presentation)
            .monospacedDigit()
            .help(presentation.accessibilityText)
            .accessibilityLabel(presentation.accessibilityText)
            .accessibilityIdentifier("menubar.status")
    }

    /// 没有目标进度时只有文字，与加环之前是同一个视图。
    @ViewBuilder
    private func content(_ presentation: MenuBarPresentation) -> some View {
        if let progress = presentation.goalProgress {
            // ---- 模板图像随菜单栏前景色；圆点样式的提示色画在环上 ----
            let ring = GoalRing.image(progress: progress, tint: GoalRing.alertTint(for: presentation) ?? .template,
                                      pulseFrame: pulseFrame, highlighted: highlighted)
            HStack(alignment: .center, spacing: GoalRing.titleSpacing) {
                Image(nsImage: ring).renderingMode(ring.isTemplate ? .template : .original).accessibilityHidden(true)
                label(presentation)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(GoalRing.accessibilityValue(progress: progress))
        } else {
            label(presentation)
        }
    }

    private func label(_ presentation: MenuBarPresentation) -> Text {
        let prefix = Text(identity == .production ? "" : "Dev · ")
        let color: Color = switch presentation.severity {
        case .normal: .primary
        case .attention: .orange
        case .critical: .red
        }
        let title = Text(presentation.text)
        if presentation.severity == .normal { return Text("\(prefix)\(title)") }
        if presentation.style == .dot && presentation.severity != .normal {
            // 目标环已经取提示色，不再另画圆点。
            if presentation.goalProgress != nil { return Text("\(prefix)\(title)") }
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
        if controller.isRecovering { return L10n.text("待确认", "Review") }
        if let session = controller.currentSession {
            let title = session.title.components(separatedBy: .newlines).joined(separator: " ")
            let shortTitle = String(title.prefix(10)) + (title.count > 10 ? "…" : "")
            let duration = TimeMath.clockDuration(TimeMath.duration(of: session, at: now))
            let prefix = session.status == .paused ? L10n.text("暂停 · ", "Paused · ") : ""
            return "\(prefix)\(shortTitle) \(duration)"
        }
        let total = TimeMath.summary(snapshot: controller.snapshot, on: now, now: now).total
        return total > 0 ? L10n.text("今日 ", "Today ") + TimeMath.formatDuration(total) : "FocusDesk"
    }

    private static func accessibilityText(controller: SessionController, now: Date) -> String {
        let name = AppIdentity.current.displayName
        if controller.isRecovering { return L10n.text("\(name)，有时间待确认", "\(name), time to review") }
        guard let session = controller.currentSession else { return L10n.text("\(name)，未开始专注", "\(name), no active session") }
        let status = FocusPresentation.status(session.status)
        let duration = TimeMath.formatDuration(TimeMath.duration(of: session, at: now))
        return L10n.text("\(name)，\(session.title)，\(status)，累计 \(duration)",
                         "\(name), \(session.title), \(status), \(duration) total")
    }
}
