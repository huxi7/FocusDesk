/**
 * [INPUT]: 依赖 MenuBarLabel 的真实标签渲染、ReminderPresentation.menu 的菜单栏文案规则与当前 ReminderPreferences。
 * [OUTPUT]: 提供 MenuBarPreview：按当前偏好渲染一条固定的暂停示例，带目标环。
 * [POS]: 显示分区菜单栏卡片的预览行。示例快照与时间固定，不读取用户记录，不写入工作区。
 *        文案与颜色经由菜单栏同一套规则生成；修改事项名称、暂停显示或提示样式后立即反映。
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

    /// 示例：专注 25 分钟后暂停 12 分 07 秒，处于第①级暂停提醒。
    static func presentation(_ preferences: ReminderPreferences) -> MenuBarPresentation {
        let pausedAt = now.addingTimeInterval(-727)
        let startedAt = pausedAt.addingTimeInterval(-1_500)
        var session = SessionRecord(title: "英语阅读", status: .paused, createdAt: startedAt, updatedAt: pausedAt)
        session.segments = [SegmentRecord(sessionID: session.id, startedAt: startedAt, endedAt: pausedAt)]
        var snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", sessions: [session])
        snapshot.reminderPreferences = preferences
        // 一小时的示例目标：25 分钟的专注让预览带上目标环。
        snapshot.dailyGoal = DailyGoal(targetSeconds: 3_600, floorSeconds: 1_800)
        return ReminderPresentation.menu(snapshot: snapshot, facts: ReminderDayFacts(snapshot: snapshot, now: now),
                                         now: now, cutoff: now.addingTimeInterval(4 * 3_600),
                                         thresholds: .fallback, reminderSeverity: .attention)
    }
}
