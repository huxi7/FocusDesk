/**
 * [INPUT]: 依赖 AppIdentity、工作区提交入口与 DevelopmentSample 的连续历史。
 * [OUTPUT]: 校验并写入 120 日 V4 模拟数据；支持空库填充和显式无备份重置。
 * [POS]: 仅打开 Dev 路径，拒绝并发 Dev；verify 不连接存储，replace 不创建备份。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import Foundation

@main
struct SeedDevelopmentData {
    @MainActor
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    @MainActor
    private static func run() async throws {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.count == 2, ["--verify", "--write-empty-dev", "--replace-dev"].contains(arguments[1]) else {
            throw FocusDeskError.invalid("用法：seed-dev.sh --verify、--write-empty-dev 或 --replace-dev（清空重写，不备份）")
        }
        let now = Date()
        if arguments[1] == "--verify" {
            for zone in ["Asia/Shanghai", "America/Los_Angeles"] {
                let timeZone = TimeZone(identifier: zone)!
                let calendar = TimeMath.calendar(timeZone: timeZone)
                for hour in [0, 1, 6, 12, 23] {
                    let date = calendar.date(bySettingHour: hour, minute: 3, second: 0, of: now)!
                    for dayStart in [0, 4, 6] {
                        let snapshot = DevelopmentSample.make(now: date, timeZone: timeZone, dayStartHour: dayStart)
                        try SnapshotValidator.validate(snapshot, now: date)
                        let decoded = try SnapshotCodec.decode(SnapshotCodec.encode(snapshot), now: date)
                        guard decoded.sessions.count == snapshot.sessions.count,
                              snapshot.sessions.count > 250,
                              snapshot.arrivals.count > 65,
                              snapshot.sessions.allSatisfy({ $0.note.hasPrefix("[模拟数据]") }),
                              snapshot.countdowns.count == 7 else {
                            throw FocusDeskError.invalid("模拟历史的覆盖范围或来源标记不完整。")
                        }
                    }
                }
            }
            print("120 日模拟历史校验通过：两个时区、五个时刻、三个日界，30 组完整快照与 JSON 往返。")
            return
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.development.rawValue).isEmpty else {
            throw FocusDeskError.invalid("请先退出 FocusDesk Dev，再写入示例。")
        }
        let directory = try AppPaths.dataDirectory(for: .development)
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let store = try SQLiteSessionStore(url: url)
        let state = try WorkspaceState(store: store)
        let replacing = arguments[1] == "--replace-dev"
        let isEmpty = state.snapshot.sessions.isEmpty && state.snapshot.categories.isEmpty &&
              state.snapshot.countdowns.isEmpty && state.snapshot.dailyGoal == nil &&
              state.snapshot.arrivals.isEmpty && state.snapshot.nextFirstTask == nil &&
              state.snapshot.reminderLedger.isEmpty &&
              state.snapshot.reminderPreferences == ReminderPreferences()
        guard replacing || isEmpty else {
            throw FocusDeskError.invalid("Dev 已有数据，未执行覆盖。需要重置时显式使用 --replace-dev。")
        }
        let zone = TimeZone(identifier: state.snapshot.timeZoneIdentifier) ?? .current
        let sample = DevelopmentSample.make(now: now, timeZone: zone)
        try SnapshotValidator.validate(sample, now: now)
        if replacing {
            // 显式重置由用户授权；单事务替换全部业务数据，不创建旧数据备份。
            try state.commit(sample, at: now, kind: .replacement)
        } else {
            let backup = try BackupService(directory: directory.appendingPathComponent("Backups"))
            let protection = try await backup.protect(state.snapshot, now: now)
            state.backupService = backup
            try state.commit(sample, at: now)
            await backup.idle()
            print("写入前保护：\(protection.path)")
        }
        guard try SQLiteSessionStore(url: url).load() == state.snapshot else {
            throw FocusDeskError.persistence("示例写入后重开不一致。")
        }
        print("已写入 Dev：\(sample.sessions.count) 条记录、\(sample.sessions.flatMap(\.segments).count) 个片段、\(sample.categories.count) 个分类、\(sample.countdowns.count) 个倒计时。")
        print("数据库：\(url.path)")
        print("统计范围：\(DayBoundary(sample).day(containing: now).adding(days: 1 - DevelopmentSample.dayCount).storageValue) 至 \(DayBoundary(sample).day(containing: now).storageValue)。")
        print("到达记录：\(sample.arrivals.count) 天；重置备份：\(replacing ? "未创建" : "已创建")。")
    }

}
