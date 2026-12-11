/**
 * [INPUT]: 依赖 AppIdentity、工作区提交入口与 DevelopmentSample 的连续历史。
 * [OUTPUT]: 校验并写入 120 日 V5 模拟数据；支持验证与写入任意隔离沙盒目录。
 * [POS]: 拒绝写入真实 FocusDesk 目录；verify 不连接存储，write-directory 专供隔离沙盒使用。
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
        let now = Date()
        if arguments.count == 2 && arguments[1] == "--verify" {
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
                              snapshot.categories.allSatisfy({ $0.colorToken != nil }),
                              snapshot.countdowns.count == 7 else {
                            throw FocusDeskError.invalid("模拟历史的覆盖范围、分类配色或来源标记不完整。")
                        }
                    }
                }
            }
            print("120 日模拟历史校验通过：两个时区、五个时刻、三个日界，30 组完整 V5 快照与 JSON 往返。")
            return
        }
        guard arguments.count == 3, arguments[1] == "--write-directory" else {
            throw FocusDeskError.invalid("用法：seed-dev.sh --verify 或 --write-directory <隔离目录>")
        }
        let target = URL(fileURLWithPath: arguments[2], isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        let liveDirectory = try AppPaths.dataDirectory(for: .production).standardizedFileURL.resolvingSymlinksInPath()
        guard target != liveDirectory, !target.path.hasPrefix(liveDirectory.path + "/") else {
            throw FocusDeskError.invalid("拒绝向真实学习库写入模拟数据。请使用隔离目录。")
        }
        try AppPaths.createDirectory(target)
        let url = target.appendingPathComponent("Workspace.sqlite")
        let store = try SQLiteSessionStore(url: url)
        let state = try WorkspaceState(store: store)
        let zone = TimeZone(identifier: state.snapshot.timeZoneIdentifier) ?? .current
        let sample = DevelopmentSample.make(now: now, timeZone: zone)
        try SnapshotValidator.validate(sample, now: now)
        try state.commit(sample, at: now, kind: .replacement)
        store.checkpointWAL()
        guard try SQLiteSessionStore(url: url).load() == state.snapshot else {
            throw FocusDeskError.persistence("示例写入后重开不一致。")
        }
        print("已写入隔离沙盒：\(sample.sessions.count) 条记录、\(sample.sessions.flatMap(\.segments).count) 个片段、\(sample.categories.count) 个分类、\(sample.countdowns.count) 个倒计时。")
        print("数据库：\(url.path)")
    }
}
