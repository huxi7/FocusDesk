/**
 * [INPUT]: 依赖 ReminderPrompt 的计数事实、ReminderAction 的稍后时长、HeroDuration 与 FocusDesign。
 * [OUTPUT]: 提供提醒浮窗的主体 MenuReminderHeader。
 * [POS]: 以常色逐秒计数未专注或暂停的时长。暂停可附目标差额与距收工时长。
 *        开工与暂停点叉稍后，开工提供当天停用。收工显示剩余分钟与计划钟点。
 *        只接收值与一个动作回调，开发预览直接装入。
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
                if prompt.kind == .wrapUp {
                    Text(prompt.title).font(.title2.weight(.semibold)).monospacedDigit()
                        .accessibilityIdentifier("reminder.title")
                } else {
                    Text(Self.caption(prompt.kind)).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        .accessibilityIdentifier("reminder.caption")
                }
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
            } else if prompt.kind != .wrapUp {
                Text(prompt.title).font(FocusDesign.title).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reminder.title")
            }
            if let stakes = prompt.stakes {
                Text(stakes).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reminder.stakes")
            }
            HStack(alignment: .firstTextBaseline, spacing: FocusDesign.PanelSpace.row) {
                Text(prompt.detail).font(prompt.kind == .wrapUp ? .callout : .caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reminder.detail")
                Spacer(minLength: 0)
                if prompt.kind == .start {
                    Button("今天不再提醒") { action(.dismiss) }
                        .font(.caption).buttonStyle(.borderless).fixedSize()
                        .accessibilityIdentifier("reminder.dismissToday")
                }
            }
        }
    }

    private var closeLabel: String {
        prompt.closeAction == .snooze ? "\(ReminderAction.snoozePresenceMinutes) 分钟后再提醒" : "关闭提醒"
    }

    static func caption(_ kind: ReminderKind) -> String {
        switch kind {
        case .start: "还没开始专注"
        case .pause: "暂停已持续"
        case .wrapUp: "临近收工"
        }
    }
}
