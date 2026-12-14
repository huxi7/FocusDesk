/**
 * [INPUT]: 依赖 L10n 的中英文文案、ReminderPrompt 的计数事实、ReminderAction 的稍后时长、HeroDuration 与 FocusDesign。
 * [OUTPUT]: 提供开工和暂停的提醒主体，以及按内容取尺寸的 WrapUpReminderCard。
 * [POS]: 开工与暂停以常色逐秒计数。点叉稍后，开工可停到明天。
 *        收工小卡独立排版剩余分钟、计划钟点与关闭按钮。
 *        实际浮窗和开发预览共用组件。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct MenuReminderHeader: View {
    let prompt: ReminderPrompt
    let action: (ReminderAction) -> Void

    /// 计数的刷新间隔，秒。
    private static let tick: TimeInterval = 1

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.caption(prompt.kind)).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("reminder.caption")
                Spacer(minLength: FocusDesign.Space.control)
                Button(closeLabel, systemImage: "xmark") { action(prompt.closeAction) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help(closeLabel)
                    .accessibilityIdentifier("reminder.dismiss")
            }
            if let since = prompt.since {
                TimelineView(.periodic(from: .now, by: Self.tick)) { context in
                    let elapsed = TimeMath.clockDuration(context.date.timeIntervalSince(since))
                    Text(HeroDuration.styled(elapsed))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityLabel(Self.caption(prompt.kind)).accessibilityValue(elapsed)
                        .accessibilityIdentifier("reminder.elapsed")
                }
            } else {
                Text(prompt.title).font(FocusDesign.title).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reminder.title")
            }
            if let stakes = prompt.stakes {
                Text(stakes).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reminder.stakes")
            }
            HStack(alignment: .firstTextBaseline, spacing: FocusDesign.PanelSpace.row) {
                Text(prompt.detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reminder.detail")
                Spacer(minLength: 0)
                if prompt.kind == .start {
                    Button(L10n.text("今天不再提醒", "Dismiss for today")) { action(.dismiss) }
                        .font(.caption).buttonStyle(.borderless).fixedSize()
                        .accessibilityIdentifier("reminder.dismissToday")
                }
            }
        }
    }

    private var closeLabel: String {
        guard prompt.closeAction == .snooze else { return L10n.text("关闭提醒", "Dismiss reminder") }
        let minutes = ReminderAction.snoozePresenceMinutes
        return L10n.text("\(minutes) 分钟后再提醒", "Remind me in \(minutes) min")
    }

    static func caption(_ kind: ReminderKind) -> String {
        switch kind {
        case .start: L10n.text("还没开始专注", "No session yet today")
        case .pause: L10n.text("暂停已持续", "Paused for")
        case .wrapUp: L10n.text("临近收工", "Almost time to wrap up")
        }
    }
}

// MARK: - 收工小卡

struct WrapUpReminderCard: View {
    let prompt: ReminderPrompt
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
            HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.row) {
                Text(prompt.title).font(.title2.weight(.semibold)).monospacedDigit()
                    .accessibilityIdentifier("reminder.title")
                Button(L10n.text("关闭提醒", "Dismiss reminder"), systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help(L10n.text("关闭提醒", "Dismiss reminder"))
                    .accessibilityIdentifier("reminder.dismiss")
            }
            Text(prompt.detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                .accessibilityIdentifier("reminder.detail")
        }
        .padding(FocusDesign.Space.card)
        .fixedSize()
    }
}
