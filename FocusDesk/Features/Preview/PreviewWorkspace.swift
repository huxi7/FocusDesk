/**
 * [INPUT]: 依赖内存 SQLite、业务控制器、固定时钟与 DayBoundary 的统计日。
 * [OUTPUT]: 提供可重置的界面示例工作区与内容场景。
 * [POS]: 开发预览的数据边界；不读取应用目录，不装配备份和生命周期桥。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

enum PreviewScenario: String, CaseIterable, Identifiable {
    case standard = "常规", longContent = "长内容", empty = "空内容", fullPins = "浮窗已满"
    var id: Self { self }
}

@Observable @MainActor
final class PreviewWorkspace: Identifiable {
    let id = UUID()
    let controller: SessionController
    let plan: FocusPlanController
    let navigation = WorkbenchNavigation(identity: .development)
    let referenceDate: Date

    init(scenario: PreviewScenario = .standard) throws {
        guard let date = ISO8601DateFormatter().date(from: "2026-11-02T07:25:00Z") else {
            throw FocusDeskError.invalid("无法建立预览日期。")
        }
        referenceDate = date
        let store = try SQLiteSessionStore(inMemory: true)
        try store.save(Self.sample(scenario: scenario, now: date))
        controller = try SessionController(store: store, clock: PreviewClock(date: date))
        let value = controller
        plan = FocusPlanController(workspace: value.workspace, now: { value.now })
        navigation.selectedDate = date
    }

    private static func sample(scenario: PreviewScenario, now: Date) -> WorkspaceSnapshot {
        let zone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: zone)
        guard scenario != .empty else { return snapshot }
        let boundary = DayBoundary(snapshot)
        let today = boundary.day(containing: now)
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "blue")
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, colorToken: "purple")
        snapshot.categories = [math, english, CategoryRecord(name: "开发", createdAt: now, updatedAt: now, colorToken: "green")]
        if scenario == .longContent {
            snapshot.categories[0].name = "课程学习与每周专题复习"
            snapshot.categories += (1...12).map {
                CategoryRecord(name: "专题分类 \($0)", createdAt: now, updatedAt: now,
                               colorToken: CategoryPalette.tokens[$0 % CategoryPalette.tokens.count])
            }
        }
        for offset in (0...6).reversed() {
            let dayStart = boundary.start(of: today.adding(days: -offset))
            guard let morning = boundary.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dayStart),
                  let afternoon = boundary.calendar.date(bySettingHour: 14, minute: 0, second: 0, of: dayStart) else { continue }
            snapshot.sessions.append(session(title: scenario == .longContent ? "高等数学 · 极限与连续，整理课堂笔记并完成本周习题" : "高等数学 · 极限与连续",
                                             categoryID: math.id, start: morning, end: morning.addingTimeInterval(5400)))
            snapshot.sessions.append(session(title: "英语 · 单词与阅读", categoryID: english.id,
                                             start: afternoon, end: afternoon.addingTimeInterval(2700)))
        }
        if let index = snapshot.sessions.indices.last {
            snapshot.sessions[index].note = scenario == .longContent
                ? (1...12).map { "第 \($0) 项：整理阅读笔记，下次继续核对。" }.joined(separator: "\n")
                : "阅读笔记已整理，下次继续核对生词。"
        }
        snapshot.dailyGoal = DailyGoal(targetSeconds: 4 * 3600, categoryIDs: [math.id, english.id])
        snapshot.countdowns = [
            CountdownRecord(title: scenario == .longContent ? "大学英语四级 · 完成阅读、听力与写作专项复习" : "大学英语四级",
                            startDay: CalendarDay(year: 2026, month: 9, day: 1), targetDay: CalendarDay(year: 2026, month: 12, day: 12)),
            CountdownRecord(title: "阶段复习", startDay: CalendarDay(year: 2026, month: 10, day: 1),
                            targetDay: CalendarDay(year: 2027, month: 3, day: 20), isPinned: scenario == .fullPins),
            CountdownRecord(title: "项目交付", startDay: CalendarDay(year: 2026, month: 11, day: 1),
                            targetDay: CalendarDay(year: 2026, month: 11, day: 20), isPinned: false)
        ]
        var archived = CountdownRecord(title: "上阶段复习", startDay: CalendarDay(year: 2026, month: 9, day: 1),
                                       targetDay: CalendarDay(year: 2026, month: 10, day: 20), isPinned: false)
        archived.isArchived = true
        snapshot.countdowns.append(archived)
        return snapshot
    }

    private static func session(title: String, categoryID: UUID, start: Date, end: Date) -> SessionRecord {
        var record = SessionRecord(title: title, categoryID: categoryID, status: .ended,
                                   createdAt: start, endedAt: end, updatedAt: end)
        record.segments = [SegmentRecord(sessionID: record.id, startedAt: start, endedAt: end)]
        return record
    }
}

@MainActor
private struct PreviewClock: FocusClock {
    let date: Date
    func read() -> ClockReading { ClockReading(wall: date, continuous: 0) }
}
