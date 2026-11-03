/**
 * [INPUT]: 依赖控制器、AppIdentity、显示时间与 TimeMath。
 * [OUTPUT]: 提供单文本状态标签；开发版始终带 Dev 前缀。
 * [POS]: App 驱动刷新；标签不创建定时器或嵌套动态容器。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct MenuBarLabel: View {
    let controller: SessionController
    let now: Date

    var body: some View {
        Text(AppIdentity.current == .development ? "Dev · \(labelText)" : labelText)
            .monospacedDigit()
            .accessibilityLabel(accessibilityText)
            .accessibilityIdentifier("menubar.status")
    }

    private var labelText: String {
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

    private var accessibilityText: String {
        let name = AppIdentity.current.displayName
        if controller.isRecovering { return "\(name)，有时间待确认" }
        guard let session = controller.currentSession else { return "\(name)，未开始专注" }
        return "\(name)，\(session.title)，\(FocusPresentation.status(session.status))，累计 \(TimeMath.formatDuration(TimeMath.duration(of: session, at: now)))"
    }
}
