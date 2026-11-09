/**
 * [INPUT]: 依赖隔离快照、固定时间、午夜日界（H = 0）与只读回顾洞察。
 * [OUTPUT]: 验证事项聚合、单日筛选、小时交集、夏令时及回拨一致。
 * [POS]: 统计派生验收；与 TimeMath、ReviewSummary 交叉核对。锁定 H = 0 与旧午夜行为一致。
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
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "America/Los_Angeles", dayStartHour: 0, sessions: [session])
        let summary = ReviewSummary(snapshot: snapshot, period: .lastWeek, filter: .all, now: now)
        let result = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
        #expect(summary.total == 10800)
        #expect(result.longestSegment == summary.total)
        #expect(result.spans.count == 1)
        #expect(result.peakHour == 1)
        #expect(result.peakHourDuration == 7200)
        let day = TimeMath.calendar(timeZone: TimeZone(identifier: snapshot.timeZoneIdentifier)!).dateInterval(of: .day, for: result.spans[0].start)!
        #expect(day.duration == 25 * 3600)
    }

    @Test("同分类精确标题跨记录聚合，成员与日期只计实际贡献")
    func aggregatesMatchingTasks() throws {
        let now = testDate("2026-11-04T12:00:00Z")
        let category = UUID()
        var first = endedSession(title: "  导数练习\n", start: testDate("2026-11-02T23:30:00Z"),
                                 end: testDate("2026-11-03T00:30:00Z"), categoryID: category)
        first.updatedAt = now
        first.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        first.segments[0].sessionID = first.id
        var second = endedSession(title: "导数练习", start: testDate("2026-11-03T10:00:00Z"),
                                  end: testDate("2026-11-03T10:30:00Z"), categoryID: category)
        second.id = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        second.segments[0].sessionID = second.id
        var latest = endedSession(title: "\t导数练习 ", start: testDate("2026-11-03T11:00:00Z"),
                                  end: testDate("2026-11-03T11:10:00Z"), categoryID: category)
        latest.id = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        latest.segments[0].sessionID = latest.id
        latest.segments.append(SegmentRecord(sessionID: latest.id, startedAt: testDate("2026-11-03T11:30:00Z"),
                                             endedAt: testDate("2026-11-03T11:50:00Z")))
        latest.endedAt = testDate("2026-11-03T11:50:00Z")
        var empty = second
        empty.id = UUID()
        empty.segments = []
        let outside = endedSession(title: "导数练习", start: testDate("2026-10-26T10:00:00Z"),
                                   end: testDate("2026-10-26T11:00:00Z"), categoryID: category)
        let sessions = [first, second, latest, empty, outside]
        let result = insights(sessions, now: now)
        let task = try #require(result.tasks.first)
        let members = [first.id, second.id, latest.id].sorted { $0.uuidString < $1.uuidString }
        #expect(result.tasks.count == 1)
        #expect(task.title == "导数练习")
        #expect(task.categoryID == category)
        #expect(task.duration == 7200)
        #expect(task.id == members.first)
        #expect(task.sessionIDs == members)
        #expect(task.latestSessionID == latest.id)
        #expect(task.id != task.latestSessionID)
        #expect(task.latestDate == testDate("2026-11-03T00:00:00Z"))
        #expect(task.recordCount == 3)
        #expect(task.activeDayCount == 2)
        #expect(result.segmentCount == 4)
        let reversed = insights(Array(sessions.reversed()), now: now)
        #expect(reversed.tasks.first?.id == task.id)
        #expect(reversed.tasks.first?.sessionIDs == task.sessionIDs)
        #expect(reversed.tasks.first?.latestSessionID == latest.id)
        #expect(first.title == "  导数练习\n")
    }

    @Test("同名的不同分类与未分类分别聚合")
    func categoriesRemainSeparate() {
        let now = testDate("2026-11-02T12:00:00Z")
        let firstCategory = UUID()
        let secondCategory = UUID()
        let start = testDate("2026-11-02T08:00:00Z")
        let categories: [UUID?] = [firstCategory, secondCategory, nil, nil]
        let sessions = categories.enumerated().map { index, category in
            endedSession(start: start.addingTimeInterval(Double(index) * 3600),
                         end: start.addingTimeInterval(Double(index) * 3600 + 600), categoryID: category)
        }
        let result = insights(sessions, now: now)
        #expect(result.tasks.count == 3)
        #expect(Set(result.tasks.map(\.categoryID)) == Set(categories))
        #expect(result.tasks.first { $0.categoryID == nil }?.recordCount == 2)
        let filtered = insights(sessions, now: now, filter: .category(firstCategory))
        #expect(filtered.tasks.count == 1)
        #expect(filtered.tasks.first?.sessionIDs == [sessions[0].id])
        let uncategorized = insights(sessions, now: now, filter: .uncategorized)
        #expect(uncategorized.tasks.count == 1)
        #expect(uncategorized.tasks.first?.duration == 1200)
    }

    @Test("仅去首尾空白，内部空白与大小写不合并")
    func titlesUseExactMatching() {
        let now = testDate("2026-11-02T12:00:00Z")
        let start = testDate("2026-11-02T08:00:00Z")
        let titles = ["Task", " Task\n", "task", "Ta sk"]
        let sessions = titles.enumerated().map { index, title in
            endedSession(title: title, start: start.addingTimeInterval(Double(index) * 600),
                         end: start.addingTimeInterval(Double(index + 1) * 600))
        }
        let result = insights(sessions, now: now)
        #expect(result.tasks.count == 3)
        #expect(result.tasks.first?.title == "Task")
        #expect(result.tasks.first?.recordCount == 2)
        #expect(Set(result.tasks.map(\.title)) == ["Task", "task", "Ta sk"])
    }

    @Test("午夜结束不把下一日计为活跃日或最近日期")
    func midnightEndUsesContributingDay() throws {
        let now = testDate("2026-11-04T12:00:00Z")
        let session = endedSession(start: testDate("2026-11-02T23:00:00Z"), end: testDate("2026-11-03T00:00:00Z"))
        let result = insights([session], now: now)
        let task = try #require(result.tasks.first)
        #expect(task.latestDate == testDate("2026-11-02T00:00:00Z"))
        #expect(task.activeDayCount == 1)
        #expect(task.recordCount == 1)
        #expect(result.spans.count == 1)
    }

    @Test("任意单日按分类裁切并排序，暂停空隙保留")
    func singleDaySpansClipFilterAndSort() throws {
        let now = testDate("2026-11-04T12:00:00Z")
        let date = testDate("2026-10-25T12:00:00Z")
        let category = UUID()
        var paused = endedSession(title: " 保留原始标题 ", start: testDate("2026-10-24T23:30:00Z"),
                                  end: testDate("2026-10-25T00:10:00Z"), categoryID: category)
        paused.segments.append(SegmentRecord(sessionID: paused.id, startedAt: testDate("2026-10-25T00:40:00Z"),
                                             endedAt: testDate("2026-10-25T01:00:00Z")))
        paused.endedAt = testDate("2026-10-25T01:00:00Z")
        let later = endedSession(start: testDate("2026-10-25T08:00:00Z"),
                                 end: testDate("2026-10-25T08:20:00Z"), categoryID: category)
        let other = endedSession(start: testDate("2026-10-25T03:00:00Z"),
                                 end: testDate("2026-10-25T04:00:00Z"), categoryID: UUID())
        let uncategorized = endedSession(start: testDate("2026-10-25T05:00:00Z"), end: testDate("2026-10-25T06:00:00Z"))
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", dayStartHour: 0, sessions: [later, other, uncategorized, paused])
        let spans = ReviewInsights.spans(snapshot: snapshot, on: date, filter: .category(category), now: now)
        #expect(spans.map(\.start) == [testDate("2026-10-25T00:00:00Z"), testDate("2026-10-25T00:40:00Z"),
                                      testDate("2026-10-25T08:00:00Z")])
        #expect(spans.map(\.sessionID) == [paused.id, paused.id, later.id])
        #expect(spans.allSatisfy { $0.categoryID == category })
        #expect(spans.first?.title == paused.title)
        #expect(spans.first?.id == ReviewFocusSpan.ID(segment: paused.segments[0].id, day: testDate("2026-10-25T00:00:00Z")))
        #expect(spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } == 3000)
        let onlyUncategorized = ReviewInsights.spans(snapshot: snapshot, on: date, filter: .uncategorized, now: now)
        #expect(onlyUncategorized.map(\.sessionID) == [uncategorized.id])
        #expect(ReviewInsights.spans(snapshot: snapshot, on: date, filter: .category(UUID()), now: now).isEmpty)
        let first = try #require(spans.first)
        #expect(first.end == testDate("2026-10-25T00:10:00Z"))
    }

    @Test("单日入口沿用工作区时区，与周期时间带一致")
    func singleDayUsesWorkspaceTimeZone() {
        let now = testDate("2026-11-03T12:00:00Z")
        let date = testDate("2026-11-03T01:00:00Z")
        let session = endedSession(start: testDate("2026-11-02T15:50:00Z"), end: testDate("2026-11-02T16:10:00Z"))
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "Asia/Shanghai", dayStartHour: 0, sessions: [session])
        let summary = ReviewSummary(snapshot: snapshot, period: .thisWeek, filter: .all, now: now)
        let result = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
        let spans = ReviewInsights.spans(snapshot: snapshot, on: date, filter: .all, now: now)
        #expect(spans.count == 1)
        #expect(spans.first?.start == testDate("2026-11-02T16:00:00Z"))
        #expect(spans.first?.end == session.segments[0].endedAt)
        #expect(spans.first?.id.day == testDate("2026-11-02T16:00:00Z"))
        #expect(spans.map(\.id) == result.spans.filter { $0.id.day == spans.first?.id.day }.map(\.id))
        #expect(result.tasks.first?.activeDayCount == 2)
        #expect(result.tasks.first?.latestDate == spans.first?.id.day)
    }

    @Test("峰值小时按真实交集累计，不按片段起点归桶")
    func peakHourUsesIntersections() {
        let now = testDate("2026-11-02T15:00:00Z")
        let category = UUID()
        let sessions = [
            endedSession(start: testDate("2026-11-02T08:50:00Z"), end: testDate("2026-11-02T10:20:00Z"), categoryID: category),
            endedSession(start: testDate("2026-11-02T08:00:00Z"), end: testDate("2026-11-02T08:30:00Z"), categoryID: category),
            endedSession(start: testDate("2026-11-02T11:00:00Z"), end: testDate("2026-11-02T14:00:00Z")),
            endedSession(start: testDate("2026-10-26T07:00:00Z"), end: testDate("2026-10-26T10:00:00Z"), categoryID: category)
        ]
        let result = insights(sessions, now: now, filter: .category(category))
        #expect(result.peakHour == 9)
        #expect(result.peakHourDuration == 3600)
        #expect(result.tasks.first?.duration == 7200)
    }

    @Test("峰值小时跨日累计，暂停空隙不增加小时贡献")
    func peakHourAccumulatesDaysAndExcludesPauses() {
        let now = testDate("2026-11-04T12:00:00Z")
        var paused = endedSession(start: testDate("2026-11-02T09:45:00Z"), end: testDate("2026-11-02T10:10:00Z"))
        paused.segments.append(SegmentRecord(sessionID: paused.id, startedAt: testDate("2026-11-02T10:20:00Z"),
                                             endedAt: testDate("2026-11-02T10:30:00Z")))
        paused.endedAt = testDate("2026-11-02T10:30:00Z")
        let nextDay = endedSession(start: testDate("2026-11-03T09:00:00Z"), end: testDate("2026-11-03T09:30:00Z"))
        let result = insights([paused, nextDay], now: now)
        #expect(result.peakHour == 9)
        #expect(result.peakHourDuration == 2700)
    }

    @Test("小时并列选较早小时，空周期没有峰值")
    func peakHourTiesAndEmpty() {
        let now = testDate("2026-11-02T12:00:00Z")
        let session = endedSession(start: testDate("2026-11-02T09:30:00Z"), end: testDate("2026-11-02T10:30:00Z"))
        let result = insights([session], now: now)
        #expect(result.peakHour == 9)
        #expect(result.peakHourDuration == 1800)
        let empty = insights([], now: now)
        #expect(empty.peakHour == nil)
        #expect(empty.peakHourDuration == 0)
    }

    @Test("整点两侧保留小数秒交集")
    func hourlyIntersectionPreservesFractions() {
        let now = testDate("2026-11-02T12:00:00Z")
        let boundary = testDate("2026-11-02T09:00:00Z")
        let session = endedSession(start: boundary.addingTimeInterval(-0.25), end: boundary.addingTimeInterval(0.5))
        let result = insights([session], now: now)
        #expect(result.peakHour == 9)
        #expect(result.peakHourDuration == 0.5)
        #expect(result.tasks.first?.duration == 0.75)
    }

    @Test("春季夏令时跳过缺失小时，按工作区钟面累计")
    func springPeakSkipsMissingHour() {
        let now = testDate("2026-03-09T20:00:00Z")
        let session = endedSession(start: testDate("2026-03-08T09:30:00Z"), end: testDate("2026-03-08T11:15:00Z"))
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "America/Los_Angeles", dayStartHour: 0, sessions: [session])
        let summary = ReviewSummary(snapshot: snapshot, period: .lastWeek, filter: .all, now: now)
        let result = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
        #expect(summary.total == 6300)
        #expect(result.tasks.first?.duration == summary.total)
        #expect(result.peakHour == 3)
        #expect(result.peakHourDuration == 3600)
    }

    @Test("半小时夏令时前跳在偏移切换处分段")
    func halfHourSpringTransition() {
        let now = testDate("2026-10-05T12:00:00Z")
        let session = endedSession(start: testDate("2026-10-03T15:20:00Z"), end: testDate("2026-10-03T16:30:00Z"))
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "Australia/Lord_Howe", dayStartHour: 0, sessions: [session])
        let summary = ReviewSummary(snapshot: snapshot, period: .lastWeek, filter: .all, now: now)
        let result = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
        #expect(result.tasks.first?.duration == 4200)
        #expect(result.peakHour == 2)
        #expect(result.peakHourDuration == 1800)
    }

    @Test("半小时夏令时回拨将重复钟面小时累计到同一桶")
    func halfHourAutumnTransition() {
        let now = testDate("2026-04-06T12:00:00Z")
        let session = endedSession(start: testDate("2026-04-04T14:15:00Z"), end: testDate("2026-04-04T15:45:00Z"))
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "Australia/Lord_Howe", dayStartHour: 0, sessions: [session])
        let summary = ReviewSummary(snapshot: snapshot, period: .lastWeek, filter: .all, now: now)
        let result = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
        #expect(result.tasks.first?.duration == 5400)
        #expect(result.peakHour == 1)
        #expect(result.peakHourDuration == 4500)
    }

    @Test("时钟回拨保留关闭片段，开放片段仍截至 now")
    func rollbackPreservesConfirmedFacts() {
        let now = testDate("2026-11-02T09:30:00Z")
        let confirmed = endedSession(start: testDate("2026-11-02T10:00:00Z"), end: testDate("2026-11-02T11:00:00Z"))
        let earlier = endedSession(start: testDate("2026-11-02T08:00:00Z"), end: testDate("2026-11-02T08:30:00Z"))
        var running = endedSession(start: testDate("2026-11-02T09:00:00Z"), end: testDate("2026-11-02T09:15:00Z"))
        running.status = .running
        running.endedAt = nil
        running.segments[0].endedAt = nil
        let sessions = [confirmed, earlier, running]
        let result = insights(sessions, now: now)
        let total = sessions.reduce(0) { $0 + TimeMath.duration(of: $1, at: now) }
        #expect(total == 7200)
        #expect(result.tasks.first?.duration == total)
        #expect(result.segmentCount == 3)
        #expect(result.averageSegment == 2400)
        #expect(result.longestSegment == 3600)
        #expect(result.spans.first { $0.sessionID == confirmed.id }?.end == confirmed.endedAt)
        #expect(result.spans.first { $0.sessionID == running.id }?.end == now)
        #expect(result.peakHour == 10)
        #expect(result.peakHourDuration == 3600)
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", dayStartHour: 0, sessions: sessions)
        let daySpans = ReviewInsights.spans(snapshot: snapshot, on: now, filter: .all, now: now)
        #expect(daySpans.map(\.id) == result.spans.map(\.id))
        #expect(daySpans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } == total)
    }

    @Test("now 回拨至开放片段起点之前时不产生负贡献")
    func openSegmentBeforeStartContributesNothing() {
        let now = testDate("2026-11-02T09:00:00Z")
        var running = endedSession(start: testDate("2026-11-02T10:00:00Z"), end: testDate("2026-11-02T11:00:00Z"))
        running.status = .running
        running.endedAt = nil
        running.segments[0].endedAt = nil
        let result = insights([running], now: now)
        #expect(TimeMath.duration(of: running, at: now) == 0)
        #expect(result.segmentCount == 0)
        #expect(result.tasks.isEmpty)
        #expect(result.spans.isEmpty)
        #expect(result.peakHour == nil)
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", dayStartHour: 0, sessions: [running])
        #expect(ReviewInsights.spans(snapshot: snapshot, on: running.createdAt, filter: .all, now: now).isEmpty)
    }

    @Test("回拨跨日保留所选周期事实，同期截止跟随已确认终点")
    func rollbackAcrossDaysExtendsComparableCutoff() {
        let now = testDate("2026-11-02T23:00:00Z")
        let confirmed = endedSession(start: testDate("2026-11-03T00:00:00Z"), end: testDate("2026-11-03T01:00:00Z"))
        let previous = endedSession(start: testDate("2026-10-26T23:30:00Z"), end: testDate("2026-10-27T01:30:00Z"))
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", dayStartHour: 0, sessions: [confirmed, previous])
        let summary = ReviewSummary(snapshot: snapshot, period: .thisWeek, filter: .all, now: now)
        let result = ReviewInsights(snapshot: snapshot, summary: summary, filter: .all, now: now)
        #expect(summary.total == 3600)
        #expect(summary.days.first { $0.date == testDate("2026-11-03T00:00:00Z") }?.total == 3600)
        #expect(result.tasks.first?.duration == summary.total)
        #expect(result.tasks.first?.latestDate == testDate("2026-11-03T00:00:00Z"))
        #expect(result.previousTotal == 5400)
        #expect(result.peakHour == 0)
        #expect(result.peakHourDuration == 3600)
        let spans = ReviewInsights.spans(snapshot: snapshot, on: confirmed.createdAt, filter: .all, now: now)
        #expect(spans.first?.end == confirmed.endedAt)
        #expect(TimeMath.duration(of: confirmed, at: now) == summary.total)
    }

    @Test("回拨后的关闭片段仍受所选周期末日裁切")
    func rollbackStillClipsToSelectedPeriod() {
        let now = testDate("2026-11-08T22:00:00Z")
        let session = endedSession(start: testDate("2026-11-08T23:30:00Z"), end: testDate("2026-11-09T01:00:00Z"))
        let result = insights([session], now: now)
        #expect(result.tasks.first?.duration == 1800)
        #expect(result.tasks.first?.latestDate == testDate("2026-11-08T00:00:00Z"))
        #expect(result.spans.first?.end == testDate("2026-11-09T00:00:00Z"))
        #expect(result.peakHour == 23)
        #expect(result.peakHourDuration == 1800)
    }

    private func insights(_ sessions: [SessionRecord], now: Date, filter: ReviewFilter = .all) -> ReviewInsights {
        let snapshot = WorkspaceSnapshot(exportedAt: now, timeZoneIdentifier: "UTC", dayStartHour: 0, sessions: sessions)
        let summary = ReviewSummary(snapshot: snapshot, period: .thisWeek, filter: filter, now: now)
        let result = ReviewInsights(snapshot: snapshot, summary: summary, filter: filter, now: now)
        #expect(result.tasks.reduce(0) { $0 + $1.duration } == summary.total)
        #expect(result.spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } == summary.total)
        return result
    }
}
