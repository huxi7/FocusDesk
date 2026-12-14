/**
 * [INPUT]: 依赖 AppIdentity 的正式显示身份、MenuBarLabel、ReminderPresentation.menu、ViewState 与当前 ReminderPreferences。
 * [OUTPUT]: 同行展示空闲与暂停胶囊。暂停示例从 05:20 起走秒，本次累计固定为 13:14。
 * [POS]: 菜单栏设置卡的首行内容。胶囊按正式版展示菜单栏与读屏文案。
 *        预览省略事项名。它只从示例快照派生文案与目标环。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct MenuBarPreview: View {
    enum Sample { case idle, paused }

    let controller: SessionController
    let preferences: ReminderPreferences
    @ViewState private var startedAt: Date?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.group) {
            badge(.idle)
            pausedBadge
        }
        .onAppear { startedAt = .now }
    }

    @ViewBuilder private var pausedBadge: some View {
        if preferences.pausedDisplay == .pauseElapsed, let startedAt {
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                badge(.paused, elapsed: context.date.timeIntervalSince(startedAt))
            }
            .transaction { $0.animation = nil }
        } else {
            badge(.paused)
        }
    }

    private func badge(_ sample: Sample, elapsed: TimeInterval = 0) -> some View {
        MenuBarLabel(controller: controller, now: Self.referenceDate,
                     presentation: Self.presentation(preferences, sample: sample, elapsed: elapsed), identity: .production)
            .padding(.horizontal, FocusDesign.Space.control)
            .padding(.vertical, FocusDesign.Space.tight)
            .background(.quaternary, in: Capsule())
    }

    // MARK: - 固定示例

    private static let referenceDate = Date(timeIntervalSinceReferenceDate: 815_000_000)
    private static let idleSample = example(status: .ended)
    private static let pausedSample = example(status: .paused)

    private static func example(status: SessionStatus) -> (snapshot: WorkspaceSnapshot, facts: ReminderDayFacts) {
        let segmentEnd = referenceDate.addingTimeInterval(-(5 * 60 + 20))
        let segmentStart = segmentEnd.addingTimeInterval(-(13 * 60 + 14))
        var session = SessionRecord(title: "FocusDesk", status: status, createdAt: segmentStart,
                                    endedAt: status == .ended ? segmentEnd : nil, updatedAt: segmentEnd)
        session.segments = [SegmentRecord(sessionID: session.id, startedAt: segmentStart, endedAt: segmentEnd)]
        var snapshot = WorkspaceSnapshot(exportedAt: referenceDate, timeZoneIdentifier: "UTC", sessions: [session])
        snapshot.dailyGoal = DailyGoal(targetSeconds: 3_600, floorSeconds: 1_800)
        return (snapshot, ReminderDayFacts(snapshot: snapshot, now: referenceDate))
    }

    static func presentation(_ preferences: ReminderPreferences, sample: Sample, elapsed: TimeInterval = 0) -> MenuBarPresentation {
        let example = sample == .idle ? idleSample : pausedSample
        var snapshot = example.snapshot
        snapshot.reminderPreferences = preferences
        snapshot.reminderPreferences.showsTitle = false
        let advances = sample == .paused && preferences.pausedDisplay == .pauseElapsed
        let now = referenceDate.addingTimeInterval(advances ? max(0, elapsed.rounded(.down)) : 0)
        return ReminderPresentation.menu(snapshot: snapshot, facts: example.facts, now: now, cutoff: .distantFuture,
                                         thresholds: .fallback, cachedPaceSeverity: sample == .idle ? .normal : .attention)
    }
}
