/**
 * [INPUT]: 依赖 CategoryTotals 的统计日派生、DayBoundary 的统计日与完整快照。
 * [OUTPUT]: 提供累计投入 CategoryUsage 及其刷新凭据 Stamp，以及按名称排序的活动行与归档行 CategoryRows。
 * [POS]: Category 的值状态，不引用 SwiftUI。CategoryView 只渲染这里的结果。
 *        全量累计逐日扫描全部记录，耗时随历史增长；派生在后台执行，凭据不变不重算。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

// MARK: - 累计投入

struct CategoryUsage: Equatable, Sendable {
    /// 近期窗口含今天，共 30 个统计日。口径与概览的近 7 天一致。
    static let recentDays = 30

    var all: [UUID: TimeInterval] = [:]
    var recent: [UUID: TimeInterval] = [:]

    init() {}

    init(snapshot: WorkspaceSnapshot, now: Date) {
        let boundary = DayBoundary(snapshot)
        let firstRecentDay = boundary.day(containing: now).adding(days: 1 - Self.recentDays)
        all = CategoryTotals.totals(snapshot: snapshot, from: nil, now: now)
        recent = CategoryTotals.totals(snapshot: snapshot, from: boundary.start(of: firstRecentDay), now: now)
    }

    /// 离开主线程派生。一年规模的全量累计在主线程上足以造成可见卡顿。
    @concurrent
    static func derive(snapshot: WorkspaceSnapshot, now: Date) async -> CategoryUsage {
        CategoryUsage(snapshot: snapshot, now: now)
    }
}

// MARK: - 刷新凭据

extension CategoryUsage {
    /// 累计投入的全部输入。凭据相等时结果相同，视图不重新派生。
    struct Stamp: Equatable {
        /// 运行中的刷新间隔。累计按分钟显示，不需要逐秒派生。
        static let runningInterval: TimeInterval = 60

        /// 未改动的记录数组与上一份共享存储，比较在常数时间内完成。
        let sessions: [SessionRecord]
        let dayStartHour: Int
        let timeZoneIdentifier: String
        /// 统计日切换时，近期窗口整体后移一天。
        let day: CalendarDay
        /// 只在运行中有值。未结束的片段随时间增长，其余状态下累计不随时间变化。
        let runningTick: Int?

        init(snapshot: WorkspaceSnapshot, now: Date) {
            sessions = snapshot.sessions
            dayStartHour = snapshot.dayStartHour
            timeZoneIdentifier = snapshot.timeZoneIdentifier
            day = DayBoundary(snapshot).day(containing: now)
            let isRunning = snapshot.sessions.contains { $0.status == .running }
            runningTick = isRunning
                ? Int((now.timeIntervalSinceReferenceDate / Self.runningInterval).rounded(.down)) : nil
        }
    }
}

// MARK: - 列表行

struct CategoryRow: Identifiable, Equatable {
    let category: CategoryRecord
    let total: TimeInterval
    let recent: TimeInterval
    /// 有记录引用的分类只能归档；没有记录的分类可以直接删除。
    let hasRecords: Bool

    var id: UUID { category.id }
}

struct CategoryRows: Equatable {
    let active: [CategoryRow]
    let archived: [CategoryRow]

    init(snapshot: WorkspaceSnapshot, usage: CategoryUsage = CategoryUsage()) {
        let referenced = Set(snapshot.sessions.compactMap(\.categoryID))
        let rows = snapshot.categories
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { category in
                CategoryRow(category: category, total: usage.all[category.id] ?? 0,
                            recent: usage.recent[category.id] ?? 0,
                            hasRecords: referenced.contains(category.id))
            }
        active = rows.filter { !$0.category.isArchived }
        archived = rows.filter(\.category.isArchived)
    }
}
