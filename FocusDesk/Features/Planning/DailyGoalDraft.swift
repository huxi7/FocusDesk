/**
 * [INPUT]: 依赖 DailyGoal、分类快照与 FocusPlanValidation。
 * [OUTPUT]: 提供目标编辑草稿、完整保存值与字段校验反馈。
 * [POS]: DailyGoalEditor 的值状态；缩小目标不改写保底，停用不丢失收工钟点，冲突只由显式重载消除。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct DailyGoalDraft {
    var goal: DailyGoal
    var allCategories: Bool
    var selectedIDs: Set<UUID>
    let baseline: DailyGoal?

    init(_ current: DailyGoal?) {
        baseline = current
        goal = current ?? DailyGoal()
        allCategories = goal.categoryIDs == nil
        selectedIDs = Set(goal.categoryIDs ?? [])
    }

    var value: DailyGoal {
        var result = goal
        result.categoryIDs = allCategories || (!goal.isEnabled && selectedIDs.isEmpty)
            ? nil : selectedIDs.sorted { $0.uuidString < $1.uuidString }
        return result
    }

    func validationMessage(in snapshot: WorkspaceSnapshot) -> String? {
        var next = snapshot
        next.dailyGoal = value
        do { try FocusPlanValidation.validate(next); return nil }
        catch { return error.localizedDescription }
    }
}
