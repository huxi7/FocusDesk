/**
 * [INPUT]: 依赖业务快照备份、原子替换、受控文件故障与计时控制器。
 * [OUTPUT]: 验证后台排队与按日合并、启动扫描、分级轮换、轮换时机、等价不重写、检查点不触发、保护快照、导出和失败保留；
 *           显式启用一年规模基准，区分主线程交出耗时与后台写入耗时。
 * [POS]: 文件集成验收；保护恢复前的已保存数据。轮换规则本身由 BackupRetentionTests 覆盖。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("本机备份", .serialized)
@MainActor
struct BackupTests {
    @Test("按日、周、月分级保留，保护快照和其他文件继续保留")
    func retentionKeepsDailyWeeklyAndMonthlyBackups() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let firstDay = testDate("2026-10-01T12:00:00Z")
        let protection = try await service.protect(validSnapshot(now: firstDay), now: firstDay)
        let protectionData = try Data(contentsOf: protection)
        let foreign = directory.appendingPathComponent("user-note.json")
        try Data("保留非备份文件".utf8).write(to: foreign)
        for day in 0..<40 {
            let now = firstDay.addingTimeInterval(Double(day) * 86_400)
            try await service.backup(validSnapshot(now: now), now: now, force: true)
        }
        // 10-25 与 11-01 来自周规则，10-31 来自月规则，其余为最近七天。
        let expected = ["2026-10-25", "2026-10-31", "2026-11-01", "2026-11-03", "2026-11-04",
                        "2026-11-05", "2026-11-06", "2026-11-07", "2026-11-08", "2026-11-09"]
        #expect(try dailyBackups(in: directory).map(\.lastPathComponent).sorted() == expected.map { "focusdesk-\($0).json" })
        #expect(try Data(contentsOf: protection) == protectionData)
        #expect(FileManager.default.fileExists(atPath: foreign.path))
        let protected = try await service.read(from: protection, now: firstDay.addingTimeInterval(41 * 86_400))
        #expect(protected.sessions.count == 1)
        #expect(protected.sessions.first?.title == "导数练习")
    }

    @Test("损坏备份保留为证据且不占保留名额")
    func corruptBackupsStayWithoutTakingSlots() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let corrupt = ["2026-09-01", "2026-10-20"].map { directory.appendingPathComponent("focusdesk-\($0).json") }
        for url in corrupt { try Data("损坏".utf8).write(to: url) }
        let service = try BackupService(directory: directory)
        #expect(service.lastSuccess == nil)
        let firstDay = testDate("2026-10-01T12:00:00Z")
        for day in 0..<9 {
            let now = firstDay.addingTimeInterval(Double(day) * 86_400)
            try await service.backup(validSnapshot(now: now), now: now, force: true)
        }
        // 较新的损坏文件若占用名额，10-03 会被删除。
        let expected = ["2026-09-01", "2026-10-03", "2026-10-04", "2026-10-05", "2026-10-06",
                        "2026-10-07", "2026-10-08", "2026-10-09", "2026-10-20"]
        #expect(try dailyBackups(in: directory).map(\.lastPathComponent).sorted() == expected.map { "focusdesk-\($0).json" })
    }

    @Test("轮换只在新建当日文件时执行")
    func pruningRunsOnlyWhenADateIsCreated() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let firstDay = testDate("2026-10-03T12:00:00Z")
        var latest = firstDay
        for day in 0..<7 {
            latest = firstDay.addingTimeInterval(Double(day) * 86_400)
            try await service.backup(validSnapshot(now: latest), now: latest, force: true)
        }
        let source = directory.appendingPathComponent("focusdesk-2026-10-09.json")
        let extra = ["2026-09-01", "2026-09-02"].map { directory.appendingPathComponent("focusdesk-\($0).json") }
        for url in extra { try FileManager.default.copyItem(at: source, to: url) }
        var snapshot = validSnapshot(now: latest)
        snapshot.sessions[0].note = "同日更新"
        try await service.backup(snapshot, now: latest.addingTimeInterval(60))
        #expect(extra.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "同日更新不轮换")
        let nextDay = latest.addingTimeInterval(86_400)
        try await service.backup(validSnapshot(now: nextDay), now: nextDay)
        // 新日期触发轮换：09-02 是九月最新一份，由周和月规则保留；09-01 被删除。
        #expect(!FileManager.default.fileExists(atPath: extra[0].path))
        #expect(FileManager.default.fileExists(atPath: extra[1].path))
    }

    @Test("等价快照不重写当日文件；文件被外部删除后重新写入")
    func equivalentSnapshotSkipsRewriteUntilFileChanges() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let now = testDate("2026-10-01T12:00:00Z")
        let snapshot = validSnapshot(now: now)
        let url = try await service.backup(snapshot, now: now)
        let written = try modificationDate(url)
        #expect(try await service.backup(snapshot, now: now.addingTimeInterval(120)) == url)
        #expect(try modificationDate(url) == written)
        #expect(service.lastSuccess == now)
        // 新进程首次遇到该日期时读盘一次，内容未变同样不重写。
        let relaunched = try BackupService(directory: directory)
        try await relaunched.backup(snapshot, now: now.addingTimeInterval(180))
        #expect(try modificationDate(url) == written)
        try FileManager.default.removeItem(at: url)
        let later = now.addingTimeInterval(240)
        try await service.backup(snapshot, now: later)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(service.lastSuccess == later)
    }

    @Test("提交只排队备份：交出后立即返回，空闲后已落盘")
    func scheduledBackupWritesInTheBackground() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let now = testDate("2026-10-01T12:00:00Z")
        service.schedule(validSnapshot(now: now), at: now)
        // 主线程尚未让出，后台写入还没开始。
        #expect(service.isBusy)
        #expect(try dailyBackups(in: directory).isEmpty)
        await service.idle()
        #expect(!service.isBusy)
        #expect(try dailyBackups(in: directory).map(\.lastPathComponent) == ["focusdesk-2026-10-01.json"])
        #expect(service.lastSuccess == now)
        #expect(service.writeCount == 1)
    }

    @Test("排队期间同一统计日只写最新一份；跨日界的前一天保留最终状态")
    func queuedBackupsCoalescePerStatisticDay() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        // 上海 10-02 03:50 仍属 10-01 统计日；04:10 属 10-02。
        let late = testDate("2026-10-01T19:50:00Z")
        for (offset, note) in ["第一版", "第二版", "最终版"].enumerated() {
            var snapshot = validSnapshot(now: late)
            snapshot.sessions[0].note = note
            service.schedule(snapshot, at: late.addingTimeInterval(Double(offset)))
        }
        let nextDay = testDate("2026-10-01T20:10:00Z")
        service.schedule(validSnapshot(now: nextDay), at: nextDay)
        await service.idle()
        #expect(service.writeCount == 2)
        let previous = try await service.read(from: directory.appendingPathComponent("focusdesk-2026-10-01.json"), now: nextDay)
        #expect(previous.sessions.first?.note == "最终版")
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("focusdesk-2026-10-02.json").path))
    }

    @Test("启动扫描在后台读取最新有效备份")
    func startupScanRunsInTheBackground() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = testDate("2026-10-01T12:00:00Z")
        try await BackupService(directory: directory).backup(validSnapshot(now: now), now: now)
        let relaunched = try BackupService(directory: directory)
        #expect(relaunched.lastSuccess == nil, "扫描结果在主线程让出后才交回")
        await relaunched.idle()
        #expect(relaunched.lastSuccess == now)
    }

    @Test("运行检查点不刷新备份；状态转换、计划与退出照常备份")
    func checkpointsDoNotTriggerBackups() throws {
        let rig = try TestRig()
        let spy = SpyBackup()
        rig.controller.backupService = spy
        try rig.controller.start(title: "检查点", categoryID: nil)
        #expect(spy.calls == 1)
        for _ in 0..<3 {
            rig.clock.advance(TimingPolicy.checkpointInterval)
            try rig.controller.checkpoint()
        }
        #expect(spy.calls == 1)
        #expect(rig.store.successfulSaves == 4, "检查点仍写入 SQLite")
        try rig.controller.pause()
        #expect(spy.calls == 2)
        let plan = FocusPlanController(workspace: rig.controller.workspace, now: { rig.clock.read().wall })
        try plan.saveGoal(DailyGoal(targetSeconds: 7_200))
        #expect(spy.calls == 3)
        try rig.controller.prepareToQuit()
        #expect(spy.calls == 4)
    }

    @Test("同一自然日更新一个快照，恢复数据来自最后一次成功保存")
    func sameDayBackupUpdatesTheExistingDate() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let first = testDate("2026-10-01T12:00:00Z")
        var snapshot = validSnapshot(now: first)
        let firstURL = try await service.backup(snapshot, now: first)
        snapshot.sessions[0].note = "同日更新"
        let later = first.addingTimeInterval(60)
        let secondURL = try await service.backup(snapshot, now: later)
        #expect(firstURL == secondURL)
        #expect(try dailyBackups(in: directory).count == 1)
        let read = try await service.read(from: secondURL, now: later)
        #expect(read.sessions.first?.note == "同日更新")
        #expect(service.lastSuccess == later)
        #expect(service.lastError == nil)
    }

    @Test("新日期写盘失败不先删除旧日期备份")
    func failedWritePreservesAllPreviousBackups() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let first = testDate("2026-10-01T12:00:00Z")
        var saved: [(URL, Data)] = []
        for day in 0..<7 {
            let now = first.addingTimeInterval(Double(day) * 86_400)
            let url = try await service.backup(validSnapshot(now: now), now: now, force: true)
            saved.append((url, try Data(contentsOf: url)))
        }
        let lastSuccess = service.lastSuccess
        let nextDay = first.addingTimeInterval(7 * 86_400)
        let blockedTarget = directory.appendingPathComponent("focusdesk-2026-10-08.json", isDirectory: true)
        try FileManager.default.createDirectory(at: blockedTarget, withIntermediateDirectories: false)
        let marker = blockedTarget.appendingPathComponent("keep.txt")
        try Data("阻止目标被替换".utf8).write(to: marker)
        await #expect(throws: (any Error).self) { try await service.backup(validSnapshot(now: nextDay), now: nextDay, force: true) }
        for (url, data) in saved { #expect(try Data(contentsOf: url) == data) }
        #expect(service.lastSuccess == lastSuccess)
        #expect(service.lastError?.isEmpty == false)
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    @Test("坏快照不能覆盖上一次成功备份")
    func invalidSnapshotDoesNotOverwriteSuccessfulBackup() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let now = testDate("2026-10-01T12:00:00Z")
        var snapshot = validSnapshot(now: now)
        let url = try await service.backup(snapshot, now: now)
        let original = try Data(contentsOf: url)
        snapshot.schemaVersion = 999
        await #expect(throws: (any Error).self) { try await service.backup(snapshot, now: now.addingTimeInterval(60), force: true) }
        #expect(try Data(contentsOf: url) == original)
        #expect(try dailyBackups(in: directory).count == 1)
    }

    @Test("保护快照与手动导出保留运行时刻的一致副本")
    func protectionAndExportDoNotEndTheLiveSession() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        let rig = try TestRig(now: testDate("2026-10-01T12:00:00Z"))
        try rig.controller.start(title: "运行中导出", categoryID: nil)
        rig.clock.advance(120)
        let now = rig.clock.read().wall
        let before = rig.controller.snapshot
        let protectedURL = try await service.protect(before, now: now)
        let exportURL = directory.appendingPathComponent("selected-export.json")
        try await service.export(before, to: exportURL, now: now)
        #expect(rig.controller.snapshot == before)
        #expect(rig.controller.currentSession?.status == .running)
        for url in [protectedURL, exportURL] {
            let copy = try await service.read(from: url, now: now.addingTimeInterval(3_600))
            let session = try #require(copy.sessions.first)
            #expect(session.status == .paused)
            #expect(TimeMath.duration(of: session, at: now.addingTimeInterval(3_600)) == 120)
        }
    }

    @Test("备份日期遵循持久化统计时区与日界")
    func backupDateUsesWorkspaceTimeZoneAndDayBoundary() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try BackupService(directory: directory)
        // 上海 10-02 00:30：午夜日界归 10-02，04:00 日界仍归 10-01。
        let now = testDate("2026-10-01T16:30:00Z")
        var midnight = validSnapshot(now: now)
        midnight.dayStartHour = 0
        #expect(try await service.backup(midnight, now: now).lastPathComponent == "focusdesk-2026-10-02.json")
        #expect(try await service.backup(validSnapshot(now: now), now: now).lastPathComponent == "focusdesk-2026-10-01.json")
    }

    @Test("一年规模单次备份耗时基准", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_PERFORMANCE"] != nil))
    func oneYearBackupBenchmark() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = testDate("2026-11-09T14:00:00Z")
        var snapshot = oneYearSnapshot(now: now)
        #expect(snapshot.sessions.flatMap(\.segments).count == 9_000)
        let service = try BackupService(directory: directory)
        await service.idle()
        var handoffs: [Double] = []
        var writes: [Double] = []
        var skips: [Double] = []
        var url = directory
        for index in 0..<12 {
            snapshot.sessions[0].note = "基准 \(index)"
            let at = now.addingTimeInterval(Double(index))
            // 主线程只交出快照；写入在后台完成，单独计时。
            handoffs.append(measureMilliseconds { service.schedule(snapshot, at: at) })
            writes.append(await measureMillisecondsAsync { await service.idle() })
            skips.append(try await measureMillisecondsAsync { url = try await service.backup(snapshot, now: at.addingTimeInterval(0.5)) })
        }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        // 新日期写入后轮换：目录内预置 22 份同规模有效备份，接近分级保留上限。
        let zone = TimeZone(identifier: snapshot.timeZoneIdentifier)!
        for offset in 1...22 {
            let day = CalendarDay(now.addingTimeInterval(-Double(offset * 16) * 86_400), timeZone: zone)
            try FileManager.default.copyItem(at: url, to: directory.appendingPathComponent("focusdesk-\(day.storageValue).json"))
        }
        var newDates: [Double] = []
        for day in 1...6 {
            let at = now.addingTimeInterval(Double(day) * 86_400)
            newDates.append(try await measureMillisecondsAsync { try await service.backup(snapshot, now: at) })
        }
        print("PERF backup-file-1y bytes=\(size)")
        reportPerformance("backup-main-handoff-1y", samples: handoffs)
        reportPerformance("backup-background-write-1y", samples: writes)
        reportPerformance("backup-equivalent-1y", samples: skips)
        // 首次轮换需完整校验目录内文件；之后同一进程只解码新增文件。
        reportPerformance("backup-new-date-first-prune-1y", samples: [newDates[0]])
        reportPerformance("backup-new-date-later-prune-1y", samples: Array(newDates.dropFirst()))
    }

    private func oneYearSnapshot(now: Date) -> WorkspaceSnapshot {
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(identifier: "Asia/Shanghai")!)
        let first = now.addingTimeInterval(-365 * 86_400)
        let category = CategoryRecord(name: "数学", createdAt: first, updatedAt: first)
        snapshot.categories = [category]
        // 3000 条记录均匀分布在一年内，每条 3 段 20 分钟片段，段间暂停 5 分钟。
        for index in 0..<3_000 {
            let start = first.addingTimeInterval(Double(index) * 365 * 86_400 / 3_000)
            let id = UUID()
            let segments = (0..<3).map { part in
                let begin = start.addingTimeInterval(Double(part) * 25 * 60)
                return SegmentRecord(sessionID: id, startedAt: begin, endedAt: begin.addingTimeInterval(20 * 60))
            }
            let end = segments[2].endedAt!
            snapshot.sessions.append(SessionRecord(id: id, title: "事项 \(index % 40)",
                categoryID: index.isMultiple(of: 2) ? category.id : nil, note: index.isMultiple(of: 5) ? "第 \(index) 条备注" : "",
                status: .ended, createdAt: start, endedAt: end, updatedAt: end, segments: segments))
        }
        return snapshot
    }

    private func modificationDate(_ url: URL) throws -> Date? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return try fresh.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private func dailyBackups(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey]).filter {
            $0.lastPathComponent.hasPrefix("focusdesk-") && $0.pathExtension == "json"
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }
}

@MainActor
private final class SpyBackup: SnapshotBackup {
    private(set) var calls = 0

    func schedule(_ snapshot: WorkspaceSnapshot, at date: Date) {
        calls += 1
    }
}
