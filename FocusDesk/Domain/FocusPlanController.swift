/**
 * [INPUT]: 依赖共享 WorkspaceState 与校准后的当前时间。
 * [OUTPUT]: 提供每日目标和日期倒计时的保存、置顶与归档。
 * [POS]: 计划动作入口；每次从最新快照修改，不持有副本。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@Observable @MainActor
final class FocusPlanController {
    let workspace: WorkspaceState
    @ObservationIgnored private let currentDate: () -> Date
    var snapshot: WorkspaceSnapshot { workspace.snapshot }
    var now: Date { currentDate() }

    init(workspace: WorkspaceState, now: @escaping () -> Date) {
        self.workspace = workspace
        currentDate = now
    }

    func saveGoal(_ goal: DailyGoal) throws {
        try workspace.update(at: now) { $0.dailyGoal = goal }
    }

    func saveCountdown(_ record: CountdownRecord) throws {
        var record = record
        record.title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        try workspace.update(at: now) { next in
            if let index = next.countdowns.firstIndex(where: { $0.id == record.id }) { next.countdowns[index] = record }
            else { next.countdowns.append(record) }
        }
    }

    func togglePin(_ record: CountdownRecord) throws {
        try workspace.update(at: now) { next in
            guard let index = next.countdowns.firstIndex(where: { $0.id == record.id }) else { return }
            next.countdowns[index].isPinned.toggle()
        }
    }

    func toggleArchive(_ record: CountdownRecord) throws {
        try workspace.update(at: now) { next in
            guard let index = next.countdowns.firstIndex(where: { $0.id == record.id }) else { return }
            next.countdowns[index].isArchived.toggle()
            next.countdowns[index].isPinned = false
        }
    }
}
