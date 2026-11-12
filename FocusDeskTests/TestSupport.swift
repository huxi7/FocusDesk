/**
 * [INPUT]: 依赖 Domain 协议与值类型，不使用真实时间。
 * [OUTPUT]: 提供可控时钟、失败存储、独立测试数据与基准计时。
 * [POS]: 测试基础设施；每个用例独占时钟与快照。基准只在显式启用的用例中调用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
@testable import FocusDesk

@MainActor
final class TestClock: FocusClock {
    private var reading: ClockReading

    init(now: Date = testDate("2026-10-28T10:00:00Z"), continuous: TimeInterval = 0) {
        reading = ClockReading(wall: now, continuous: continuous)
    }

    func read() -> ClockReading { reading }

    func advance(_ seconds: TimeInterval) {
        reading.wall = reading.wall.addingTimeInterval(seconds)
        reading.continuous += seconds
    }

    func jumpWall(by seconds: TimeInterval) {
        reading.wall = reading.wall.addingTimeInterval(seconds)
    }
}

@MainActor
final class MemorySessionStore: SessionStore {
    var snapshot: WorkspaceSnapshot
    var failSaves = false
    private(set) var saveAttempts = 0
    private(set) var successfulSaves = 0

    init(snapshot: WorkspaceSnapshot) { self.snapshot = snapshot }

    func load() throws -> WorkspaceSnapshot { snapshot }

    func save(_ snapshot: WorkspaceSnapshot) throws {
        saveAttempts += 1
        if failSaves { throw FocusDeskError.persistence("测试注入的保存失败") }
        self.snapshot = snapshot
        successfulSaves += 1
    }
}

@MainActor
struct TestRig {
    let clock: TestClock
    let store: MemorySessionStore
    let controller: SessionController

    init(now: Date = testDate("2026-10-28T10:00:00Z"), dayStartHour: Int = DayBoundary.defaultStartHour) throws {
        clock = TestClock(now: now)
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.dayStartHour = dayStartHour
        store = MemorySessionStore(snapshot: snapshot)
        controller = try SessionController(store: store, clock: clock)
    }
}

func testDate(_ value: String) -> Date {
    ISO8601DateFormatter().date(from: value)!
}

func endedSession(
    title: String = "导数练习",
    start: Date,
    end: Date,
    categoryID: UUID? = nil,
    source: RecordSource = .timer,
    createdAt: Date? = nil
) -> SessionRecord {
    let id = UUID()
    return SessionRecord(
        id: id, title: title, categoryID: categoryID, status: .ended,
        createdAt: createdAt ?? start, endedAt: end, updatedAt: end, source: source,
        segments: [SegmentRecord(sessionID: id, startedAt: start, endedAt: end, source: source)]
    )
}

func validSnapshot(now: Date = testDate("2026-10-28T12:00:00Z")) -> WorkspaceSnapshot {
    let start = now.addingTimeInterval(-3_600)
    // 单分类样本：V5 迁移按创建顺序分配第一个令牌，与此处保持一致。
    let category = CategoryRecord(name: "数学", createdAt: start, updatedAt: start, colorToken: CategoryPalette.tokens[0])
    let session = endedSession(start: start, end: now.addingTimeInterval(-1_800), categoryID: category.id)
    return WorkspaceSnapshot(
        exportedAt: now, timeZoneIdentifier: "Asia/Shanghai",
        categories: [category], sessions: [session]
    )
}

func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("FocusDeskTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

/// 基准计时：返回毫秒。
@MainActor
func measureMilliseconds(_ work: () throws -> Void) rethrows -> Double {
    let start = ContinuousClock.now
    try work()
    let elapsed = start.duration(to: .now).components
    return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
}

/// 继承调用方的隔离域，闭包不跨越并发边界。
func measureMillisecondsAsync(isolation: isolated (any Actor)? = #isolation,
                              _ work: () async throws -> Void) async rethrows -> Double {
    let start = ContinuousClock.now
    try await work()
    let elapsed = start.duration(to: .now).components
    return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
}

func reportPerformance(_ name: String, samples: [Double]) {
    let sorted = samples.sorted()
    print("PERF \(name) median=\(sorted[sorted.count / 2])ms p95=\(sorted[Int(Double(sorted.count - 1) * 0.95)])ms max=\(sorted.last!)ms")
}
