/**
 * [INPUT]: 依赖 MenuBarLabel 的真实标签渲染、ReminderPresentation.menu 的菜单栏文案规则与当前 ReminderPreferences。
 * [OUTPUT]: 提供 MenuBarPreview：默认显示“暂停 05:20”与目标环。
 * [POS]: 显示分区菜单栏卡片的预览行。示例快照与时间固定，不读取用户记录，不写入工作区。
 *        文案与颜色复用菜单栏规则。预览固定隐藏事项名，仍反映暂停显示和提示样式。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct MenuBarPreview: View {
    /// MenuBarLabel 要求传入控制器；presentation 已给出，标签不读取它。
    let controller: SessionController
    let preferences: ReminderPreferences

    var body: some View {
        MenuBarLabel(controller: controller, now: Self.now, presentation: Self.presentation(preferences))
            .padding(.horizontal, FocusDesign.Space.control)
            .padding(.vertical, FocusDesign.Space.tight)
            .background(.quaternary, in: Capsule())
    }

    // MARK: - 固定示例

    /// 任意固定时刻。只用于推算示例时长，不显示日期。
    static let now = Date(timeIntervalSinceReferenceDate: 815_000_000)

    /// 示例：专注 25 分钟后暂停 5 分 20 秒，处于第①级暂停提醒。
    static func presentation(_ preferences: ReminderPreferences) -> MenuBarPresentation {
        let pauseDuration: TimeInterval = 5 * 60 + 20
        let pausedAt = now.addingTimeInterval(-pauseDuration)
        let startedAt = pausedAt.addingTimeInterval(-1_500)
        var session = SessionRecord(title: "专注", status: .paused, createdAt: startedAt, updatedAt: pausedAt)
        session.segments = [SegmentRecord(sessionID: session.id, startedAt: startedAt, endedAt: pausedAt)]
        var snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", sessions: [session])
        snapshot.reminderPreferences = preferences
        snapshot.reminderPreferences.showsTitle = false
        // 一小时的示例目标：25 分钟的专注让预览带上目标环。
        snapshot.dailyGoal = DailyGoal(targetSeconds: 3_600, floorSeconds: 1_800)
        return ReminderPresentation.menu(snapshot: snapshot, facts: ReminderDayFacts(snapshot: snapshot, now: now),
                                         now: now, cutoff: now.addingTimeInterval(4 * 3_600),
                                         thresholds: .fallback, reminderSeverity: .attention)
    }
}
