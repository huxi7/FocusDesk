/**
 * [INPUT]: 依赖 AppIdentity、工作区提交入口与当前统计日。
 * [OUTPUT]: 显式写入空 Dev 库的模拟记录、目标与倒计时。
 * [POS]: 一次性开发工具；拒绝覆盖已有数据和运行中的 Dev。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import Foundation

@main
struct SeedDevelopmentData {
    @MainActor
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    @MainActor
    private static func run() throws {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.count == 2, ["--verify", "--write-empty-dev"].contains(arguments[1]) else {
            throw FocusDeskError.invalid("用法：seed-dev.sh --verify 或 --write-empty-dev")
        }
        let now = Date()
        if arguments[1] == "--verify" {
            for zone in ["Asia/Shanghai", "America/Los_Angeles"] {
                let timeZone = TimeZone(identifier: zone)!
                let calendar = TimeMath.calendar(timeZone: timeZone)
                for hour in [0, 1, 6, 12, 23] {
                    let date = calendar.date(bySettingHour: hour, minute: 3, second: 0, of: now)!
                    let snapshot = makeSample(now: date, timeZone: timeZone)
                    try SnapshotValidator.validate(snapshot, now: date)
                    _ = try SnapshotCodec.decode(SnapshotCodec.encode(snapshot), now: date)
                }
            }
            print("示例数据校验通过：两个时区、五个时刻、JSON 往返。")
            return
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.development.rawValue).isEmpty else {
            throw FocusDeskError.invalid("请先退出 FocusDesk Dev，再写入示例。")
        }
        let directory = try AppPaths.dataDirectory(for: .development)
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let store = try SQLiteSessionStore(url: url)
        let state = try WorkspaceState(store: store)
        guard state.snapshot.sessions.isEmpty, state.snapshot.categories.isEmpty,
              state.snapshot.countdowns.isEmpty, state.snapshot.dailyGoal == nil else {
            throw FocusDeskError.invalid("Dev 已有数据，未执行覆盖。")
        }
        let zone = TimeZone(identifier: state.snapshot.timeZoneIdentifier) ?? .current
        let sample = makeSample(now: now, timeZone: zone)
        let backup = try BackupService(directory: directory.appendingPathComponent("Backups"))
        let protection = try backup.protect(state.snapshot, now: now)
        state.backupService = backup
        try state.commit(sample, at: now)
        guard try SQLiteSessionStore(url: url).load() == state.snapshot else {
            throw FocusDeskError.persistence("示例写入后重开不一致。")
        }
        print("已写入 Dev：\(sample.sessions.count) 条记录、\(sample.sessions.flatMap(\.segments).count) 个片段、\(sample.categories.count) 个分类、\(sample.countdowns.count) 个倒计时。")
        print("数据库：\(url.path)")
        print("写入前保护：\(protection.path)")
    }

    private static func makeSample(now: Date, timeZone: TimeZone) -> WorkspaceSnapshot {
        let calendar = TimeMath.calendar(timeZone: timeZone)
        // 示例按统计日排布：today 为当前统计日的日界时刻，各日 09:00 等钟点落在同一统计日内。
        let today = DayBoundary(timeZone: timeZone, startHour: DayBoundary.defaultStartHour).start(containing: now)
        let created = calendar.date(byAdding: .day, value: -14, to: today)!
        let math = CategoryRecord(name: "数学", createdAt: created, updatedAt: created)
        let english = CategoryRecord(name: "英语", createdAt: created, updatedAt: created)
        let coding = CategoryRecord(name: "开发", createdAt: created, updatedAt: created)
        var result = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: timeZone.identifier,
                                       categories: [math, english, coding])
        for offset in (1...14).reversed() where ![4, 10].contains(offset) {
            let date = calendar.date(byAdding: .day, value: -offset, to: today)!
            let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date)!
            let afternoon = calendar.date(bySettingHour: 14, minute: 0, second: 0, of: date)!
            result.sessions.append(session("高等数学 · 极限与连续", category: math.id,
                ranges: [(morning, morning.addingTimeInterval(Double(55 + offset % 4 * 25) * 60))],
                note: "已完成例题 \(offset + 8)，下次继续课后练习。"))
            result.sessions.append(session(offset.isMultiple(of: 2) ? "英语阅读" : "单词复习", category: english.id,
                ranges: [(afternoon, afternoon.addingTimeInterval(Double(35 + offset % 3 * 20) * 60))],
                note: "整理了生词和长难句。"))
            if offset.isMultiple(of: 3) {
                let evening = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: date)!
                result.sessions.append(session("工作台开发", category: coding.id,
                    ranges: [(evening, evening.addingTimeInterval(65 * 60))], note: "完成交互检查。"))
            }
        }
        let available = now.timeIntervalSince(today)
        if available > 6 * 3600 {
            result.sessions.append(session("英语阅读", category: english.id,
                ranges: [(now.addingTimeInterval(-5 * 3600), now.addingTimeInterval(-4 * 3600))], note: "完成两篇阅读。"))
            result.sessions.append(session("高数练习", category: math.id,
                ranges: [(now.addingTimeInterval(-3 * 3600), now.addingTimeInterval(-2 * 3600))], note: "整理错题。"))
        }
        if available > 3 * 60 {
            let span = min(90 * 60, available - 60)
            let first = now.addingTimeInterval(-span)
            let ranges = [(first, first.addingTimeInterval(span * 0.4)),
                          (first.addingTimeInterval(span * 0.55), first.addingTimeInterval(span * 0.9))]
            var paused = session("高等数学 · 极限与连续", category: math.id,
                                 ranges: ranges, note: "例题 12 已完成，下次从第 48 页继续。")
            paused.status = .paused
            paused.endedAt = nil
            result.sessions.append(paused)
        }
        result.dailyGoal = DailyGoal(targetSeconds: 6 * 3600, categoryIDs: [math.id, english.id])
        func day(_ offset: Int) -> CalendarDay {
            CalendarDay(calendar.date(byAdding: .day, value: offset, to: today)!, timeZone: timeZone)
        }
        result.countdowns = [
            CountdownRecord(title: "四级考试（示例）", startDay: day(-60), targetDay: day(40)),
            CountdownRecord(title: "阶段复习（示例）", startDay: day(-30), targetDay: day(138)),
            CountdownRecord(title: "项目交付（示例）", startDay: day(-14), targetDay: day(12), isPinned: false)
        ]
        return result
    }

    private static func session(_ title: String, category: UUID, ranges: [(Date, Date)], note: String) -> SessionRecord {
        var record = SessionRecord(title: title, categoryID: category, note: "[模拟数据] \(note)",
            status: .ended, createdAt: ranges[0].0, endedAt: ranges.last!.1, updatedAt: ranges.last!.1)
        record.segments = ranges.map { SegmentRecord(sessionID: record.id, startedAt: $0.0, endedAt: $0.1) }
        return record
    }
}
