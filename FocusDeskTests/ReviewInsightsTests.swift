/**
 * [INPUT]: 依赖隔离快照、固定时间与只读回顾洞察。
 * [OUTPUT]: 验证同期截止、分类范围、跨日计数和夏令时片段。
 * [POS]: 防止概览指标偏离实际记录；不依赖界面文字。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("回顾洞察")
struct ReviewInsightsTests {
    @Test("本周与上一周使用相同截止时刻和分类范围")
    func comparableWindow() {
        let now = testDate("2026-11-02T12:00:00Z")
        let category = UUID()
        let sessions = [
            endedSession(start: testDate("2026-11-02T10:00:00Z"), end: testDate("2026-11-02T11:00:00Z"), categoryID: category),
            endedSession(start: testDate("2026-10-26T10:00:00Z"), end: testDate("2026-10-26T14:00:00Z"), categoryID: category),
            endedSession(start: testDate("2026-10-26T08:00:00Z"), end: testDate("2026-10-26T09:00:00Z"))
        ]
        let result = insights(sessions, now: now, filter: .category(category))
        #expect(result.previousTotal == 7200)
        #expect(result.segmentCount == 1)
        #expect(result.averageSegment == 3600)
        #expect(result.tasks.count == 1)
    }

    @Test("跨午夜的一个片段计数一次，时间带按日拆成两段")
    func midnightSplit() {
        let now = testDate("2026-11-04T12:00:00Z")
        let session = endedSession(start: testDate("2026-11-02T23:30:00Z"), end: testDate("2026-11-03T00:30:00Z"))
        let result = insights([session], now: now)
        #expect(result.segmentCount == 1)
        #expect(result.longestSegment == 3600)
        #expect(result.spans.count == 2)
        #expect(Set(result.spans.map(\.id)).count == 2)
        #expect(result.spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } == 3600)
        #expect(result.tasks.first?.latestDate == testDate("2026-11-03T00:00:00Z"))
    }

    @Test("暂停空隙不累计，开放片段截止到当前时间")
    func gapsAndRunning() {
        let now = testDate("2026-11-02T12:00:00Z")
        var session = endedSession(start: testDate("2026-11-02T09:00:00Z"), end: testDate("2026-11-02T10:00:00Z"))
        session.segments.append(SegmentRecord(sessionID: session.id, startedAt: testDate("2026-11-02T11:30:00Z")))
        let result = insights([session], now: now)
        #expect(result.segmentCount == 2)
        #expect(result.tasks.first?.duration == 5400)
        #expect(result.averageSegment == 2700)
        #expect(result.longestSegment == 3600)
        #expect(result.spans.last?.end == now)
    }

    @Test("时段起点裁切，空记录和不匹配分类不产生指标")
    func boundariesAndEmpty() {
        let now = testDate("2026-11-02T12:00:00Z")
        let session = endedSession(start: testDate("2026-11-01T23:30:00Z"), end: testDate("2026-11-02T00:30:00Z"))
        let result = insights([session], now: now)
        #expect(result.longestSegment == 1800)
        #expect(result.tasks.first?.duration == 1800)
        let empty = insights([session], now: now, filter: .category(UUID()))
        #expect(empty.segmentCount == 0)
        #expect(empty.averageSegment == 0)
        #expect(empty.previousTotal == 0)
        #expect(empty.tasks.isEmpty && empty.spans.isEmpty)
    }

    @Test("夏令时回拨日保留真实三小时，不按钟面差扣除一小时")
    func daylightSaving() {
        let now = testDate("2026-11-02T20:00:00Z")
        let session = endedSession(start: testDate("2026-11-01T07:30:00Z"), end: testDate("2026-11-01T10:30:00Z"))
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "America/Los_Angeles", sessions: [session])
        let summary = ReviewSummary(snapshot: snapshot, period: .lastWeek, filter: .all, now: now)
        let result = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
        #expect(summary.total == 10800)
        #expect(result.longestSegment == summary.total)
        #expect(result.spans.count == 1)
        let day = TimeMath.calendar(timeZone: TimeZone(identifier: snapshot.timeZoneIdentifier)!).dateInterval(of: .day, for: result.spans[0].start)!
        #expect(day.duration == 25 * 3600)
    }

    private func insights(_ sessions: [SessionRecord], now: Date, filter: ReviewFilter = .all) -> ReviewInsights {
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", sessions: sessions)
        let summary = ReviewSummary(snapshot: snapshot, period: .thisWeek, filter: filter, now: now)
        let result = ReviewInsights(snapshot: snapshot, summary: summary, filter: filter, now: now)
        #expect(result.tasks.reduce(0) { $0 + $1.duration } == summary.total)
        return result
    }
}
