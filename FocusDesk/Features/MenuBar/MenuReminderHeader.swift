/**
 * [INPUT]: 依赖 ReminderPrompt 的计数起点、代价事实与颜色等级，HeroDuration 的大号时长，FocusDesign 的浮窗间距。
 * [OUTPUT]: 提供提醒浮窗的主体 MenuReminderHeader 与等级色 ReminderSeverity.tint。
 * [POS]: 提醒模式下浮窗的视觉中心。逐秒计数未专注或暂停的时长，随后是代价事实与来历。
 *        只陈述事实：紧迫感来自正在走的数字，不来自评价。
 *        不复制计时按钮；“稍后”是唯一的额外动作。收工提醒没有计数，只写标题与事实。
 *        只接收值与一个动作回调，开发预览直接装入。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

extension ReminderSeverity {
    /// 与菜单栏提示同一组系统语义色。
    var tint: Color {
        switch self {
        case .normal: .primary
        case .attention: .orange
        case .critical: .red
        }
    }
}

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
                Button("关闭提醒", systemImage: "xmark") { action(.dismiss) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .accessibilityIdentifier("reminder.dismiss")
            }
            if let since = prompt.since {
                TimelineView(.periodic(from: .now, by: Self.tick)) { context in
                    let elapsed = TimeMath.clockDuration(context.date.timeIntervalSince(since))
                    Text(HeroDuration.styled(elapsed)).foregroundStyle(prompt.severity.tint)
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
                if prompt.actions.contains(.snooze) {
                    Button("30 分钟后再提醒") { action(.snooze) }
                        .font(.caption).buttonStyle(.borderless).fixedSize()
                        .help("在场满 30 分钟后重新提醒")
                        .accessibilityIdentifier("reminder.snooze")
                }
            }
        }
    }

    static func caption(_ kind: ReminderKind) -> String {
        switch kind {
        case .start: "还没开始专注"
        case .pause: "暂停已持续"
        case .wrapUp: "临近收工"
        }
    }
}
