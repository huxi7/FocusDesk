/**
 * [INPUT]: 依赖真实 SQLite 存储、独立连接与可控时钟。
 * [OUTPUT]: 验证写入互斥、V5 扩展列兼容、冲突、运行检查点、事务回滚、日期精度与重开一致。
 * [POS]: 存储集成验收；每个用例只访问独占临时目录。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("SQLite 存储", .serialized)
@MainActor
struct PersistenceTests {
    @Test("带扩展列的 V5 工作区可计时、保存和重开，保留原列值")
    func v5ExtraColumnsSurviveCheckpoint() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let clock = TestClock()
        var sample = validSnapshot(now: clock.read().wall)
        let day = DayBoundary(sample).day(containing: sample.exportedAt)
        sample.countdowns = [CountdownRecord(title: "考试", startDay: day, targetDay: day.adding(days: 14))]
        try SQLiteSessionStore(url: url).save(sample)
        try SQLiteTestAccess.execute("""
            ALTER TABLE workspace ADD COLUMN agent_access TEXT NOT NULL DEFAULT 'disabled';
            ALTER TABLE countdowns ADD COLUMN category_ids TEXT;
            UPDATE countdowns SET category_ids = '[]';
            """, at: url)
        let controller = try SessionController(store: SQLiteSessionStore(url: url), clock: clock)
        #expect(controller.snapshot == sample)
        try controller.start(title: "练习", categoryID: sample.categories.first?.id)
        clock.advance(TimingPolicy.checkpointInterval)
        try controller.checkpoint()
        clock.advance(60)
        try controller.end()
        #expect(try SQLiteSessionStore(url: url).load() == controller.snapshot)
        #expect(try SQLiteTestAccess.strings("SELECT agent_access FROM workspace", at: url) == ["disabled"])
        #expect(try SQLiteTestAccess.strings("SELECT category_ids FROM countdowns", at: url) == ["[]"])
    }

    @Test("应用写入权按库互斥，进程释放后可重获，查询不争用写入权")
    func writerLifetime() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        do {
            let lease = try WorkspaceWriter(database: url)
            defer { withExtendedLifetime(lease) {} }
            #expect(throws: FocusDeskError.self) { try WorkspaceWriter(database: url) }
            _ = try WorkspaceWriter(database: directory.appendingPathComponent("other.sqlite"))
            let store = try SQLiteSessionStore(url: url)
            #expect(try SQLiteSessionStore(url: url).load() == store.load())
        }
        _ = try WorkspaceWriter(database: url)
    }

    @Test("两份控制器并行，旧设置不能删除新记录", arguments: [false, true])
    func stalePreferencesCannotOverwriteRecords(reloadStore: Bool) throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let clock = TestClock()
        let a = try SessionController(store: SQLiteSessionStore(url: url), clock: clock)
        let other = try SQLiteSessionStore(url: url)
        let b = try SessionController(store: other, clock: clock)
        let original = b.snapshot
        b.draftTitle = "保留草稿"
        try a.start(title: "已写入", categoryID: nil)
        clock.advance(600)
        try a.end()
        if reloadStore { _ = try other.load() }
        var preferences = b.snapshot.reminderPreferences
        preferences.showsTitle.toggle()
        #expect(throws: FocusDeskError.workspaceChanged) { try b.savePreferences(preferences) }
        #expect(throws: FocusDeskError.workspaceChanged) { try b.prepareToQuit() }
        #expect(b.snapshot == original)
        #expect(b.draftTitle == "保留草稿")
        #expect(try SQLiteSessionStore(url: url).load() == a.snapshot)
    }

    @Test("检查点第二次更新失败时完整回滚，外部数据变化后拒写")
    func checkpointRollbackAndConflict() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let clock = TestClock()
        let controller = try SessionController(store: SQLiteSessionStore(url: url), clock: clock)
        try controller.start(title: "高数", categoryID: nil)
        let original = controller.snapshot
        clock.advance(30)
        try SQLiteTestAccess.execute("""
            CREATE TRIGGER abort_timestamp BEFORE UPDATE OF exported_at ON workspace
            BEGIN SELECT RAISE(ABORT, 'FAIL'); END;
            """, at: url)
        #expect(throws: FocusDeskError.self) { try controller.checkpoint() }
        #expect(controller.snapshot == original)
        #expect(try SQLiteSessionStore(url: url).load() == original)
        try SQLiteTestAccess.execute("DROP TRIGGER abort_timestamp;", at: url)
        try controller.checkpoint()
        let saved = controller.snapshot
        #expect(saved.recovery?.lastConfirmedAt == clock.read().wall)
        #expect(try SQLiteSessionStore(url: url).load() == saved)
        try SQLiteTestAccess.execute("UPDATE sessions SET note = '另一份笔记'", at: url)
        clock.advance(30)
        #expect(throws: FocusDeskError.workspaceChanged) { try controller.checkpoint() }
        #expect(controller.snapshot == saved)
        #expect(try SQLiteSessionStore(url: url).load().sessions.first?.note == "另一份笔记")
    }

    @Test("五万条历史的计时检查点不重复遍历历史", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_PERFORMANCE"] != nil))
    func checkpointPerformance() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let now = clock.read().wall
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let store = try SQLiteSessionStore(url: url)
        var snapshot = WorkspaceSnapshot.empty(now: now)
        snapshot.sessions = (1...50_000).map { index in
            let start = now.addingTimeInterval(-3600 * Double(50_001 - index))
            return endedSession(start: start, end: start.addingTimeInterval(1500))
        }
        try store.save(snapshot)
        let controller = try SessionController(store: store, clock: clock)
        try controller.start(title: "运行中", categoryID: nil)
        var times: [Double] = []
        for sample in 0...31 {
            clock.advance(TimingPolicy.checkpointInterval)
            let time = try measureMilliseconds { try controller.checkpoint() }
            if sample > 0 { times.append(time) }
        }
        reportPerformance("checkpoint-controller-50000", samples: times)
        let p95 = times.sorted()[Int(Double(times.count - 1) * 0.95)]
        #expect(p95 < 1_000 / 60)
        #expect(try SQLiteSessionStore(url: url).load() == controller.snapshot)
    }

    @Test("全部字段、多分类和多片段的小数 Date 重开后精确一致")
    func onDiskStoreReopensWithExactValues() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("FocusDesk.sqlite")
        let now = testDate("2026-10-01T12:00:00Z").addingTimeInterval(17.0 / 997.0)
        let expected = completeSnapshot(now: now)
        try write(expected, to: url)
        let reopened = try SQLiteSessionStore(url: url)
        let actual = try reopened.load()
        #expect(actual == expected)
        #expect(actual.categories.count == 2)
        #expect(actual.sessions.count == 3)
        #expect(actual.sessions.flatMap(\.segments).count == 5)
        #expect(actual.timeZoneIdentifier == "America/Los_Angeles")
        #expect(try SQLiteTestAccess.strings("PRAGMA application_id;", at: url) == [String(0x4644534B)])
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version;", at: url) == [String(SQLiteSchema.version)])
        try SnapshotValidator.validate(actual, now: now)
    }

    @Test("持久化检查点在新控制器中形成稳定待确认区间")
    func checkpointSurvivesClosingTheStore() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("FocusDesk.sqlite")
        let start = testDate("2026-10-01T10:00:00Z")
        _ = try performAndClose(at: url, now: start) { controller, clock in
            try controller.start(title: "磁盘恢复", categoryID: nil)
            clock.advance(20 * 60)
            try controller.checkpoint()
        }
        let reopened = try SQLiteSessionStore(url: url)
        let now = start.addingTimeInterval(3_600)
        let controller = try SessionController(store: reopened, clock: TestClock(now: now))
        #expect(controller.isRecovering)
        #expect(controller.snapshot.recovery?.pendingStart == start.addingTimeInterval(20 * 60))
        #expect(controller.snapshot.recovery?.pendingEnd == now)
        #expect(TimeMath.duration(of: try #require(controller.currentSession), at: now) == 20 * 60)
        #expect(try reopened.load() == controller.snapshot)
        let secondStore = try SQLiteSessionStore(url: url)
        let second = try SessionController(store: secondStore, clock: TestClock(now: now.addingTimeInterval(3_600)))
        #expect(second.snapshot.recovery == controller.snapshot.recovery)
        #expect(second.currentSession?.segments == controller.currentSession?.segments)
    }

    @Test("正常退出落盘为暂停，重开不增加离线时间")
    func cleanQuitSurvivesASeparateStoreConnection() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("FocusDesk.sqlite")
        let start = testDate("2026-10-01T10:00:00Z")
        let expected = try performAndClose(at: url, now: start) { controller, clock in
            try controller.start(title: "正常收工", categoryID: nil)
            clock.advance(40 * 60)
            try controller.prepareToQuit()
        }
        let store = try SQLiteSessionStore(url: url)
        #expect(try store.load() == expected)
        let now = start.addingTimeInterval(5 * 3_600)
        let reopened = try SessionController(store: store, clock: TestClock(now: now))
        #expect(reopened.currentSession?.status == .paused)
        #expect(!reopened.isRecovering)
        #expect(TimeMath.duration(of: try #require(reopened.currentSession), at: now) == 40 * 60)
    }

    @Test("真实 SQLite trigger 中断切换后，旧记录与独立连接读数保持不变")
    func abortedSwitchRollsBackDatabaseAndController() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("FocusDesk.sqlite")
        let start = testDate("2026-10-01T10:00:00Z")
        let store = try SQLiteSessionStore(url: url)
        try store.save(.empty(now: start, timeZone: TimeZone(secondsFromGMT: 0)!))
        let clock = TestClock(now: start)
        let controller = try SessionController(store: store, clock: clock)
        try controller.start(title: "原事项", categoryID: nil)
        clock.advance(60)
        let before = controller.snapshot
        try SQLiteTestAccess.installSessionAbort(at: url)
        #expect(throws: FocusDeskError.self) { try controller.switchSession(title: "新事项", categoryID: nil) }
        #expect(controller.snapshot == before)
        #expect(try store.load() == before)
        #expect(try SQLiteTestAccess.strings("SELECT status FROM sessions;", at: url) == ["running"])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM segments WHERE ended_at IS NULL;", at: url) == ["1"])
        #expect(try SQLiteSessionStore(url: url).load() == before)

        try SQLiteTestAccess.removeSessionAbort(at: url)
        try controller.switchSession(title: "新事项", categoryID: nil)
        #expect(controller.snapshot.sessions.count == 2)
        #expect(controller.snapshot.sessions[0].status == .ended)
        #expect(controller.currentSession?.title == "新事项")
        #expect(try SQLiteSessionStore(url: url).load() == controller.snapshot)
        try SnapshotValidator.validate(controller.snapshot, now: clock.read().wall)
    }

    @Test("替换事务中途失败回滚分类和记录，删除 trigger 后可重试")
    func abortedReplacementRestoresDeletedAndUpdatedRows() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("FocusDesk.sqlite")
        let now = testDate("2026-10-01T12:00:00Z")
        let initial = completeSnapshot(now: now)
        let store = try SQLiteSessionStore(url: url)
        try store.save(initial)
        let controller = try SessionController(store: store, clock: TestClock(now: now))
        let before = controller.snapshot
        var incoming = validSnapshot(now: now)
        incoming.categories[0].name = "替换后的分类"
        incoming.sessions[0].title = "替换后的记录"
        try SQLiteTestAccess.installSessionAbort(at: url)
        #expect(throws: FocusDeskError.self) { try controller.replace(with: incoming) }
        #expect(controller.snapshot == before)
        #expect(try store.load() == before)
        #expect(try SQLiteSessionStore(url: url).load() == before)
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM categories;", at: url) == ["2"])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM sessions;", at: url) == ["3"])

        try SQLiteTestAccess.removeSessionAbort(at: url)
        try controller.replace(with: incoming)
        #expect(controller.snapshot.sessions == incoming.sessions)
        #expect(controller.snapshot.categories == incoming.categories)
        #expect(try SQLiteSessionStore(url: url).load() == controller.snapshot)
    }

    @Test("三段事项切换重开仍是三条记录，分类总量保持一致")
    func switchedHistoryReopensWithoutPartialRecords() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("FocusDesk.sqlite")
        let start = testDate("2026-10-01T10:00:00Z")
        let expected = try performAndClose(at: url, now: start) { controller, clock in
            try controller.saveCategory(id: nil, name: "数学")
            try controller.saveCategory(id: nil, name: "英语")
            let math = try #require(controller.snapshot.categories.first { $0.name == "数学" })
            let english = try #require(controller.snapshot.categories.first { $0.name == "英语" })
            try controller.start(title: "练习", categoryID: math.id)
            clock.advance(30 * 60)
            try controller.switchSession(title: "阅读", categoryID: english.id)
            clock.advance(20 * 60)
            try controller.switchSession(title: "练习", categoryID: math.id)
            clock.advance(40 * 60)
            try controller.end()
        }
        let actual = try SQLiteSessionStore(url: url).load()
        #expect(actual == expected)
        #expect(actual.sessions.count == 3)
        let summary = TimeMath.summary(snapshot: actual, on: start, now: actual.exportedAt)
        let math = try #require(summary.categories.first { $0.name == "数学" })
        let english = try #require(summary.categories.first { $0.name == "英语" })
        #expect(math.duration == 4_200.0)
        #expect(english.duration == 1_200.0)
        #expect(summary.total == 5_400.0)
    }

    @Test("替换恢复的待确认区间在新连接和重复重开后保持原样")
    func replacedRecoveryStateSurvivesReopening() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("FocusDesk.sqlite")
        let now = testDate("2026-10-01T12:00:00Z").addingTimeInterval(23.0 / 997.0)
        var incoming = completeSnapshot(now: now)
        let pendingStart = try #require(incoming.recovery?.lastConfirmedAt)
        incoming.recovery?.pendingStart = pendingStart
        incoming.recovery?.pendingEnd = now
        incoming.recovery?.cleanExit = false
        incoming.recovery?.reason = "替换恢复后继续等待核对"
        let expected = try performAndClose(at: url, now: now) { controller, _ in
            try controller.replace(with: incoming)
        }
        let store = try SQLiteSessionStore(url: url)
        #expect(try store.load() == expected)
        let reopened = try SessionController(store: store, clock: TestClock(now: now.addingTimeInterval(3_600)))
        #expect(reopened.isRecovering)
        #expect(reopened.currentSession?.status == .paused)
        #expect(reopened.snapshot.recovery == expected.recovery)
        #expect(reopened.snapshot.sessions == expected.sessions)
        #expect(try SQLiteSessionStore(url: url).load() == reopened.snapshot)
    }

    @Test("存储拒绝非法候选快照后原数据库仍可重开")
    func invalidReplacementPreservesThePreviousDatabase() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("FocusDesk.sqlite")
        let now = testDate("2026-10-01T12:00:00Z")
        let initial = validSnapshot(now: now)
        let store = try SQLiteSessionStore(url: url)
        try store.save(initial)
        var invalid = initial
        invalid.sessions[0].segments[0].sessionID = UUID()
        #expect(throws: FocusDeskError.self) { try store.save(invalid) }
        #expect(try store.load() == initial)
        #expect(try SQLiteSessionStore(url: url).load() == initial)
    }

    @Test("未知数据库版本被拒绝，原业务行和版本标记保持不变")
    func unknownSchemaVersionIsNotRecreated() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("FocusDesk.sqlite")
        let initial = validSnapshot(now: testDate("2026-10-01T12:00:00Z"))
        try write(initial, to: url)
        try SQLiteTestAccess.execute("PRAGMA user_version = 999;", at: url)
        #expect(throws: FocusDeskError.self) { try SQLiteSessionStore(url: url) }
        #expect(try SQLiteTestAccess.strings("PRAGMA user_version;", at: url) == ["999"])
        #expect(try SQLiteTestAccess.strings("PRAGMA application_id;", at: url) == [String(0x4644534B)])
        #expect(try SQLiteTestAccess.strings("SELECT title FROM sessions;", at: url) == [initial.sessions[0].title])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM segments;", at: url) == ["1"])
    }

    @Test("有外部数据的 SQLite 库不作为空库初始化", arguments: ["unmarked", "foreignMarker"])
    func unrelatedDatabaseIsPreserved(kind: String) throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Other.sqlite")
        try SQLiteTestAccess.execute("""
            CREATE TABLE user_records (id INTEGER PRIMARY KEY, body TEXT NOT NULL);
            INSERT INTO user_records(body) VALUES ('必须保留的外部数据');
            """, at: url, create: true)
        if kind == "foreignMarker" {
            try SQLiteTestAccess.execute("PRAGMA application_id = 12345; PRAGMA user_version = 7;", at: url)
        }
        let original = try Data(contentsOf: url)
        #expect(throws: FocusDeskError.self) { try SQLiteSessionStore(url: url) }
        #expect(try Data(contentsOf: url) == original)
        #expect(try SQLiteTestAccess.strings("SELECT body FROM user_records;", at: url) == ["必须保留的外部数据"])
        #expect(try SQLiteTestAccess.strings("SELECT count(*) FROM sqlite_master WHERE name = 'sessions';", at: url) == ["0"])
    }

    @Test("随机内容与截断 SQLite 文件均报错且保留原始字节", arguments: ["garbage", "truncated"])
    func corruptDatabaseIsNotCleared(kind: String) throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Broken.sqlite")
        let original: Data
        if kind == "truncated" {
            try write(validSnapshot(now: testDate("2026-10-01T12:00:00Z")), to: url)
            original = Data(try Data(contentsOf: url).prefix(100))
        } else {
            original = Data("FocusDeskTests invalid SQLite file\u{0000}保留损坏证据".utf8)
        }
        try original.write(to: url)
        #expect(throws: FocusDeskError.self) { try SQLiteSessionStore(url: url) }
        #expect(try Data(contentsOf: url) == original)
    }

    @Test("检查点只更新元数据，不重写事项和片段行")
    func checkpointDoesNotRewriteBusinessRows() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let store = try SQLiteSessionStore(url: url)
        let clock = TestClock(now: testDate("2026-10-01T10:00:00Z"))
        let controller = try SessionController(store: store, clock: clock)
        try controller.start(title: "保持历史行稳定", categoryID: nil)
        let original = controller.snapshot.sessions
        try SQLiteTestAccess.execute("""
            CREATE TRIGGER no_session_rewrite BEFORE UPDATE ON sessions
            BEGIN SELECT RAISE(ABORT, 'UNEXPECTED_SESSION_UPDATE'); END;
            CREATE TRIGGER no_segment_rewrite BEFORE UPDATE ON segments
            BEGIN SELECT RAISE(ABORT, 'UNEXPECTED_SEGMENT_UPDATE'); END;
            """, at: url)
        clock.advance(30)
        try controller.checkpoint()
        let saved = try SQLiteSessionStore(url: url).load()
        #expect(saved.sessions == original)
        #expect(saved.recovery?.lastConfirmedAt == clock.read().wall)
    }

    @Test("时钟回拨后的已确认片段跨连接保留，仍等待核对")
    func backwardsClockKeepsPersistedEvidence() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let clock = TestClock(now: testDate("2026-10-01T10:00:00Z"))
        let controller = try SessionController(store: SQLiteSessionStore(url: url), clock: clock)
        try controller.start(title: "回拨证据", categoryID: nil)
        clock.advance(60)
        try controller.checkpoint()
        clock.advance(10)
        clock.jumpWall(by: -7_200)
        #expect(throws: FocusDeskError.self) { try controller.checkpoint() }
        let expected = controller.snapshot
        let reopened = try SessionController(store: SQLiteSessionStore(url: url), clock: clock)
        #expect(reopened.isRecovering)
        #expect(reopened.snapshot == expected)
        let session = try #require(reopened.currentSession)
        #expect(TimeMath.duration(of: session, at: clock.read().wall) == 60)
        #expect(throws: FocusDeskError.self) { try reopened.resume() }
    }

    @Test("独立内存库互不共享业务记录")
    func inMemoryStoresAreIsolated() throws {
        let first = try SQLiteSessionStore(inMemory: true)
        let second = try SQLiteSessionStore(inMemory: true)
        try first.save(validSnapshot(now: testDate("2026-10-01T12:00:00Z")))
        #expect(try first.load().sessions.count == 1)
        #expect(try second.load().sessions.isEmpty)
    }

    @Test("退出前 WAL 合并将日志落回主库并截断 WAL 文件，保留完整快照")
    func walCheckpointTruncatesLogAndPreservesSnapshot() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let walURL = URL(fileURLWithPath: url.path + "-wal")
        let now = testDate("2026-10-01T12:00:00Z")
        let expected = completeSnapshot(now: now)
        let store = try SQLiteSessionStore(url: url)
        try store.save(expected)
        let sizeBefore = (try? FileManager.default.attributesOfItem(atPath: walURL.path)[.size] as? Int) ?? 0
        #expect(sizeBefore > 0)
        store.checkpointWAL()
        let sizeAfter = (try? FileManager.default.attributesOfItem(atPath: walURL.path)[.size] as? Int) ?? 0
        #expect(sizeAfter == 0)
        #expect(try SQLiteSessionStore(url: url).load() == expected)
    }

    // MARK: - 完整持久化样本

    private func completeSnapshot(now: Date) -> WorkspaceSnapshot {
        let math = CategoryRecord(name: "数学", createdAt: now.addingTimeInterval(-9_000.12345), updatedAt: now.addingTimeInterval(-100.98765))
        let english = CategoryRecord(name: "英语", createdAt: now.addingTimeInterval(-8_000.45678), updatedAt: now.addingTimeInterval(-200.87654), isArchived: true)
        var first = endedSession(title: "数学双片段", start: now.addingTimeInterval(-7_200.125), end: now.addingTimeInterval(-6_600.375), categoryID: math.id)
        first.note = "保留中文、换行\n和小数秒"
        first.isEdited = true
        first.segments[0].isEdited = true
        let secondRange = SegmentRecord(sessionID: first.id, startedAt: now.addingTimeInterval(-6_000.625), endedAt: now.addingTimeInterval(-5_400.875), source: .manual, isEdited: true)
        first.segments.append(secondRange)
        first.endedAt = secondRange.endedAt
        first.updatedAt = now.addingTimeInterval(-5_300.23456)
        let second = endedSession(title: "英文补记", start: now.addingTimeInterval(-3_600.00123), end: now.addingTimeInterval(-3_000.98765), categoryID: english.id, source: .manual, createdAt: now.addingTimeInterval(-2_500.76543))
        var paused = endedSession(title: "未分类暂停", start: now.addingTimeInterval(-1_800.31415), end: now.addingTimeInterval(-1_200.27182))
        let last = SegmentRecord(sessionID: paused.id, startedAt: now.addingTimeInterval(-900.123456), endedAt: now.addingTimeInterval(-600.654321))
        paused.segments.append(last)
        paused.status = .paused
        paused.endedAt = nil
        paused.updatedAt = last.endedAt!
        return WorkspaceSnapshot(
            exportedAt: now, timeZoneIdentifier: "America/Los_Angeles",
            categories: [english, math], sessions: [paused, first, second],
            recovery: RecoveryRecord(sessionID: paused.id, segmentID: nil, lastConfirmedAt: last.endedAt!, cleanExit: true, reason: "退出前已保存")
        )
    }

    private func write(_ snapshot: WorkspaceSnapshot, to url: URL) throws {
        let store = try SQLiteSessionStore(url: url)
        try store.save(snapshot)
    }

    private func performAndClose(
        at url: URL, now: Date, action: (SessionController, TestClock) throws -> Void
    ) throws -> WorkspaceSnapshot {
        let store = try SQLiteSessionStore(url: url)
        try store.save(.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!))
        let clock = TestClock(now: now)
        let controller = try SessionController(store: store, clock: clock)
        try action(controller, clock)
        return controller.snapshot
    }
}
