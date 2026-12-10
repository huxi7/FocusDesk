/**
 * [INPUT]: 依赖工作区记录、最近列表的移除标记与控制器保存边界。
 * [OUTPUT]: 按标题和分类聚合最近事项，提供移除与撤销。
 * [POS]: 移除只标记当时已有的记录。下次专注产生新的记录，自然重新入列。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct RecentItem: Identifiable {
    struct Key: Hashable {
        let title: String
        let categoryID: UUID?

        init(_ session: SessionRecord) {
            title = session.title
            categoryID = session.categoryID
        }
    }

    static let menuLimit = 8
    let id: Key
    let lastUsed: Date
}

extension WorkspaceSnapshot {
    var recentItems: [RecentItem] {
        var latest: [RecentItem.Key: Date] = [:]
        for session in sessions where !hiddenRecentSessionIDs.contains(session.id) {
            let key = RecentItem.Key(session)
            let used = session.segments.lazy.map(\.startedAt).max() ?? session.createdAt
            latest[key] = max(latest[key] ?? used, used)
        }
        return latest.map { RecentItem(id: $0.key, lastUsed: $0.value) }.sorted {
            if $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
            if $0.id.title != $1.id.title { return $0.id.title < $1.id.title }
            return ($0.id.categoryID?.uuidString ?? "") < ($1.id.categoryID?.uuidString ?? "")
        }
    }
}

extension SessionController {
    /// 返回确实发生变化的记录 ID，撤销时只恢复这一次移除。
    func removeRecentItems(_ keys: Set<RecentItem.Key>) throws -> Set<UUID> {
        var next = snapshot
        let removed = Set(next.sessions.lazy.filter { keys.contains(RecentItem.Key($0)) }.map(\.id))
            .subtracting(next.hiddenRecentSessionIDs)
        guard !removed.isEmpty else { return [] }
        next.hiddenRecentSessionIDs.formUnion(removed)
        try commit(next, at: try checkedReading())
        return removed
    }

    func undoRecentRemoval(_ ids: Set<UUID>) throws {
        var next = snapshot
        guard !next.hiddenRecentSessionIDs.isDisjoint(with: ids) else { return }
        next.hiddenRecentSessionIDs.subtract(ids)
        try commit(next, at: try checkedReading())
    }
}
