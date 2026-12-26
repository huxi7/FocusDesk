/**
 * [INPUT]: 依赖 DayBoundary、TimeMath、ReviewSummary、ReviewInsights、月历换算、节奏刻度与真实 SQLite 临时库。
 * [OUTPUT]: 验证公历日期顺序与存储值一致、H = 0 与午夜行为一致、H = 4 的跨日界片段、夏令时、跳时与重复时、月历选择、
 *           本周起点、倒计时的今天、浮窗“今日”、设置保存、刻度标签，以及 JSON 与 SQLite 往返。
 *           收工精确到分钟，缺失钟点取跳变瞬间，重复钟点取第一次。
 * [POS]: 统计日界的专项验收；午夜语义的既有用例在各自文件中显式设 H = 0。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("统计日界")
@MainActor
struct DayBoundaryTests {
    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!

    @Test("年月日的比较顺序与定宽存储值一致")
    func calendarDayOrdering() throws {
        let dates = try ["0001-01-01", "0999-12-31", "1000-01-01", "2024-02-28", "2024-02-29",
                         "2024-03-01", "2024-10-01", "9999-12-31"].map { try CalendarDay(storageValue: $0) }
        for lhs in dates {
            for rhs in dates {
                #expect((lhs < rhs) == (lhs.storageValue < rhs.storageValue))
            }
        }
    }

    @Test("H = 0 时统计日与午夜日历逐项一致，含午夜切换夏令时的时区")
    func midnightBoundaryMatchesCalendar() throws {
        let windows = [("Asia/Shanghai", "2026-11-05T00:00:00Z"), ("America/Los_Angeles", "2026-03-06T00:00:00Z"),
                       ("America/Los_Angeles", "2026-10-30T00:00:00Z"), ("Europe/London", "2026-03-27T00:00:00Z"),
                       ("America/Havana", "2026-03-06T00:00:00Z"), ("Australia/Lord_Howe", "2026-10-02T00:00:00Z")]
        for (identifier, first) in windows {
            let zone = try #require(TimeZone(identifier: identifier))
            let calendar = TimeMath.calendar(timeZone: zone)
            let boundary = DayBoundary(timeZone: zone, startHour: 0)
            // 五天内每 37 分钟取一个时刻，覆盖跳时、重复时与非整点偏移。
            for step in 0..<(5 * 24 * 60 / 37) {
                let instant = testDate(first).addingTimeInterval(Double(step) * 37 * 60)
                #expect(boundary.interval(containing: instant) == calendar.dateInterval(of: .day, for: instant), "\(identifier) \(instant)")
                #expect(boundary.day(containing: instant) == CalendarDay(instant, timeZone: zone))
            }
        }
    }

    @Test("零点后收工计入当晚；跨 04:00 的片段在日界处拆分，记录保持完整")
    func lateNightWorkBelongsToTheEvening() {
        let lateNight = endedSession(title: "收尾", start: local("2026-11-07 23:30"), end: local("2026-11-08 00:24"))
        let crossing = endedSession(title: "通宵", start: local("2026-11-09 03:30"), end: local("2026-11-09 04:30"))
        var snapshot = WorkspaceSnapshot(exportedAt: local("2026-11-09 12:00"), timeZoneIdentifier: shanghai.identifier,
                                         sessions: [lateNight, crossing])
        let now = snapshot.exportedAt
        #expect(TimeMath.summary(snapshot: snapshot, on: local("2026-11-07 12:00"), now: now).total == 54 * 60)
        #expect(TimeMath.summary(snapshot: snapshot, on: local("2026-11-08 12:00"), now: now).total == 30 * 60)
        #expect(TimeMath.summary(snapshot: snapshot, on: local("2026-11-09 12:00"), now: now).total == 30 * 60)
        let spans = ReviewInsights.spans(snapshot: snapshot, on: local("2026-11-09 03:59"), filter: .all, now: now)
        #expect(spans.map(\.start) == [local("2026-11-09 03:30")])
        #expect(spans.map(\.end) == [local("2026-11-09 04:00")])
        #expect(snapshot.sessions[1].segments.count == 1, "拆分只发生在派生统计中")
        snapshot.dayStartHour = 0
        #expect(TimeMath.summary(snapshot: snapshot, on: local("2026-11-07 12:00"), now: now).total == 30 * 60)
        #expect(TimeMath.summary(snapshot: snapshot, on: local("2026-11-08 12:00"), now: now).total == 24 * 60)
    }

    @Test("夏令时日的统计日长度为 23 或 25 小时；起点不存在时取其后第一个有效时刻")
    func daylightSavingDays() throws {
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let four = DayBoundary(timeZone: losAngeles, startHour: 4)
        #expect(four.interval(of: day("2026-03-07")) == DateInterval(start: testDate("2026-03-07T12:00:00Z"), end: testDate("2026-03-08T11:00:00Z")))
        #expect(four.interval(of: day("2026-03-08")).duration == 24 * 3600)
        #expect(four.interval(of: day("2026-10-31")).duration == 25 * 3600)
        // 01:00 在秋季回拨日重复出现，取第一次。
        let one = DayBoundary(timeZone: losAngeles, startHour: 1)
        #expect(one.start(of: day("2026-11-01")) == testDate("2026-11-01T08:00:00Z"))
        #expect(one.interval(of: day("2026-11-01")).duration == 25 * 3600)
        // 伦敦 03-29 的 01:00 不存在，起点取 02:00 BST。
        let london = DayBoundary(timeZone: try #require(TimeZone(identifier: "Europe/London")), startHour: 1)
        #expect(london.start(of: day("2026-03-29")) == testDate("2026-03-29T01:00:00Z"))
        #expect(london.interval(of: day("2026-03-28")).duration == 24 * 3600)
        #expect(london.interval(of: day("2026-03-29")).duration == 23 * 3600)
        // 豪勋爵岛 02:00 跳到 02:30。
        let lordHowe = DayBoundary(timeZone: try #require(TimeZone(identifier: "Australia/Lord_Howe")), startHour: 2)
        #expect(lordHowe.start(of: day("2026-10-04")) == testDate("2026-10-03T15:30:00Z"))
        #expect(lordHowe.interval(of: day("2026-10-04")).duration == 23.5 * 3600)
    }

    @Test("收工的缺失分钟取跳变瞬间，覆盖整小时、半小时和午夜缺口", arguments: [
        ("America/Los_Angeles", "2026-03-08", 150, "2026-03-08T10:00:00Z"),
        ("Australia/Lord_Howe", "2026-10-04", 135, "2026-10-03T15:30:00Z"),
        ("America/Havana", "2026-03-08", 30, "2026-03-08T05:00:00Z")
    ])
    func missingEndOfDayMinute(_ sample: (String, String, Int, String)) throws {
        let boundary = DayBoundary(timeZone: try #require(TimeZone(identifier: sample.0)), startHour: 0)
        let calendarDay = day(sample.1)
        let expected = testDate(sample.3)
        #expect(boundary.instant(hour: sample.2 / 60, minute: sample.2 % 60, on: calendarDay) == expected)
        #expect(boundary.endOfDay(calendarDay, minutes: sample.2) == expected)
    }

    @Test("收工的重复分钟取第一次，覆盖整小时、半小时和午夜回拨", arguments: [
        ("America/Los_Angeles", "2026-11-01", 90, "2026-11-01T08:30:00Z"),
        ("Australia/Lord_Howe", "2026-04-05", 105, "2026-04-04T14:45:00Z"),
        ("America/Havana", "2026-11-01", 30, "2026-11-01T04:30:00Z")
    ])
    func repeatedEndOfDayMinute(_ sample: (String, String, Int, String)) throws {
        let boundary = DayBoundary(timeZone: try #require(TimeZone(identifier: sample.0)), startHour: 0)
        #expect(boundary.endOfDay(day(sample.1), minutes: sample.2) == testDate(sample.3))
    }

    @Test("缺口之后的有效分钟保留钟点，整点默认调用保持兼容", arguments: [
        ("America/Los_Angeles", "2026-03-08", 195, "2026-03-08T10:15:00Z"),
        ("Australia/Lord_Howe", "2026-10-04", 155, "2026-10-03T15:35:00Z"),
        ("America/Havana", "2026-03-08", 75, "2026-03-08T05:15:00Z"),
        ("Asia/Shanghai", "2026-11-09", 30, "2026-11-08T16:30:00Z")
    ])
    func validEndOfDayMinute(_ sample: (String, String, Int, String)) throws {
        let boundary = DayBoundary(timeZone: try #require(TimeZone(identifier: sample.0)), startHour: 0)
        let calendarDay = day(sample.1)
        #expect(boundary.endOfDay(calendarDay, minutes: sample.2) == testDate(sample.3))
        #expect(boundary.instant(hour: 4, on: calendarDay) == boundary.instant(hour: 4, minute: 0, on: calendarDay))
    }

    @Test("早于日界的收工按次日钟点反解，跨跳时仍留在指定统计日")
    func overnightEndOfDayResolvesTheFollowingCalendarDay() throws {
        let boundary = DayBoundary(timeZone: try #require(TimeZone(identifier: "America/Los_Angeles")), startHour: 4)
        let previousDay = day("2026-03-07")
        let end = boundary.endOfDay(previousDay, minutes: 150)
        #expect(end == testDate("2026-03-08T10:00:00Z"))
        #expect(boundary.day(containing: end) == previousDay)
    }

    @Test("月历按所点公历日期换算，避开午夜落入前一统计日")
    func calendarSelectionAvoidsTheMidnightTrap() {
        let boundary = DayBoundary(timeZone: shanghai, startHour: 4)
        let current = local("2026-11-08 01:00")
        #expect(boundary.day(containing: current) == day("2026-11-07"))
        #expect(CalendarDay(boundary.start(containing: current), timeZone: shanghai) == day("2026-11-07"), "日期按钮显示 11-07")
        let midnight = local("2026-11-08 00:00")
        #expect(boundary.day(containing: midnight) == day("2026-11-07"), "按时刻归属会落入前一统计日")
        let selected = ReviewCalendar.selection(midnight, current: current, boundary: boundary)
        #expect(selected == local("2026-11-08 04:00"))
        #expect(selected.map(boundary.day(containing:)) == day("2026-11-08"))
        #expect(ReviewCalendar.selection(local("2026-11-07 04:00"), current: current, boundary: boundary) == nil)
        #expect(ReviewCalendar.selection(local("2026-11-05 00:00"), current: current, boundary: boundary) == local("2026-11-05 04:00"))
    }

    @Test("本周从周一的日界开始；日界前仍属上一统计日")
    func weekStartsAtMondayBoundary() {
        let snapshot = WorkspaceSnapshot(exportedAt: local("2026-11-09 05:00"), timeZoneIdentifier: shanghai.identifier)
        let boundary = DayBoundary(snapshot)
        let beforeBoundary = ReviewPeriod.thisWeek.dates(now: local("2026-11-09 02:00"), boundary: boundary)
        #expect(beforeBoundary.first == local("2026-11-02 04:00"))
        #expect(beforeBoundary.last == local("2026-11-08 04:00"))
        let afterBoundary = ReviewPeriod.thisWeek.dates(now: local("2026-11-09 05:00"), boundary: boundary)
        #expect(afterBoundary.first == local("2026-11-09 04:00"))
        #expect(ReviewPeriod.lastWeek.dates(now: local("2026-11-09 05:00"), boundary: boundary).first == local("2026-11-02 04:00"))
        #expect(ReviewPeriod.recent.dates(now: local("2026-11-09 02:00"), boundary: boundary)
            == (2...8).map { local(String(format: "2026-11-%02d 04:00", $0)) })
        let summary = ReviewSummary(snapshot: snapshot, period: .thisWeek, filter: .all, now: local("2026-11-09 05:00"))
        #expect(summary.days.map(\.isFuture) == [false, true, true, true, true, true, true])
    }

    @Test("倒计时的今天与新建默认日期按统计日计算")
    func countdownTodayFollowsTheBoundary() {
        let snapshot = WorkspaceSnapshot(exportedAt: local("2026-11-09 01:00"), timeZoneIdentifier: shanghai.identifier)
        let boundary = DayBoundary(snapshot)
        let exam = CountdownRecord(title: "考试", startDay: day("2026-11-01"), targetDay: day("2026-11-09"))
        #expect(exam.remainingLabel(on: boundary.day(containing: local("2026-11-09 01:00"))) == "还剩 1 天")
        #expect(exam.remainingLabel(on: boundary.day(containing: local("2026-11-09 04:00"))) == "就是今天")
        let navigation = WorkbenchNavigation(identity: .development)
        navigation.addCountdown(in: snapshot, now: local("2026-11-09 01:00"))
        guard case .countdown(let draft) = navigation.planEditor else {
            Issue.record("应打开倒计时编辑")
            return
        }
        #expect(draft.startDay == day("2026-11-08"))
        #expect(draft.targetDay == day("2026-12-08"))
    }

    @Test("凌晨查看时，今日专注与目标仍是当晚的全部投入")
    func todayTotalAfterMidnightIncludesTheEvening() {
        let evening = endedSession(start: local("2026-11-07 21:00"), end: local("2026-11-08 00:20"))
        var snapshot = WorkspaceSnapshot(exportedAt: local("2026-11-08 00:30"), timeZoneIdentifier: shanghai.identifier,
                                         sessions: [evening])
        let now = snapshot.exportedAt
        #expect(TimeMath.summary(snapshot: snapshot, on: now, now: now).total == 200 * 60)
        #expect(DailyGoal().duration(snapshot: snapshot, on: now, now: now) == 200 * 60)
        #expect(ReviewSummary.dayText(snapshot: snapshot, date: now, now: now).hasPrefix("2026-11-07 · 专注回顾"))
        snapshot.dayStartHour = 0
        #expect(TimeMath.summary(snapshot: snapshot, on: now, now: now).total == 20 * 60)
    }

    @Test("设置中的日界经统一提交保存，统计立即按新日界重算")
    func savingTheBoundaryRecomputesStatistics() throws {
        let rig = try TestRig(now: testDate("2026-10-29T03:00:00Z"))
        try rig.controller.saveSession(expected: nil, draft: SessionDraft(title: "复习", categoryID: nil, ranges: [
            TimeRange(start: testDate("2026-10-28T23:30:00Z"), end: testDate("2026-10-29T00:30:00Z"))
        ]))
        let now = rig.clock.read().wall
        #expect(TimeMath.summary(snapshot: rig.controller.snapshot, on: now, now: now).total == 3600)
        let saves = rig.store.successfulSaves
        try rig.controller.saveDayStartHour(0)
        #expect(rig.store.successfulSaves == saves + 1)
        #expect(rig.store.snapshot.dayStartHour == 0)
        #expect(TimeMath.summary(snapshot: rig.controller.snapshot, on: now, now: now).total == 1800)
        #expect(throws: FocusDeskError.self) { try rig.controller.saveDayStartHour(7) }
        #expect(rig.controller.snapshot.dayStartHour == 0)
        try rig.controller.saveDayStartHour(0)
        #expect(rig.store.successfulSaves == saves + 1, "相同值不再提交")
    }

    @Test("节奏刻度从日界到次日日界，标签取真实钟点")
    func rhythmTicksFollowTheBoundary() throws {
        func labels(_ boundary: DayBoundary, _ value: CalendarDay) -> [String] {
            ReviewRhythm.ticks(in: boundary.interval(of: value), boundary: boundary).map(\.label)
        }
        let date = day("2026-11-07")
        #expect(labels(DayBoundary(timeZone: shanghai, startHour: 0), date) == ["00", "06", "12", "18", "24"])
        #expect(labels(DayBoundary(timeZone: shanghai, startHour: 4), date) == ["04", "10", "16", "22", "04"])
        let six = DayBoundary(timeZone: shanghai, startHour: 6)
        #expect(labels(six, date) == ["06", "12", "18", "00", "06"])
        #expect(ReviewRhythm.ticks(in: six.interval(of: date), boundary: six).map(\.position) == [0, 0.25, 0.5, 0.75, 1])
        let losAngeles = DayBoundary(timeZone: try #require(TimeZone(identifier: "America/Los_Angeles")), startHour: 4)
        let positions = ReviewRhythm.ticks(in: losAngeles.interval(of: day("2026-03-07")), boundary: losAngeles).map(\.position)
        // 跳时发生在次日 02:00，之前的刻度按 23 小时的实际时长定位。
        let expected: [Double] = [0, 6, 12, 18, 23].map { $0 / 23 }
        #expect(positions == expected)
    }

    @Test("日界随 JSON 与 SQLite 往返；旧版本取 04:00，越界与缺失被拒绝")
    func boundaryRoundTripsThroughStorage() throws {
        let now = testDate("2026-11-02T12:00:00Z")
        var expected = validSnapshot(now: now)
        expected.dayStartHour = 2
        let data = try SnapshotCodec.encode(expected)
        #expect(try SnapshotCodec.decode(data, now: now).dayStartHour == 2)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["dayStartHour"] = 7
        #expect(throws: FocusDeskError.self) { try SnapshotCodec.decode(JSONSerialization.data(withJSONObject: object), now: now) }
        object.removeValue(forKey: "dayStartHour")
        #expect(throws: FocusDeskError.self) { try SnapshotCodec.decode(JSONSerialization.data(withJSONObject: object), now: now) }
        object["schemaVersion"] = 2
        #expect(try SnapshotCodec.decode(JSONSerialization.data(withJSONObject: object), now: now).dayStartHour == 4)

        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        try SQLiteSessionStore(url: url).save(expected)
        #expect(try SQLiteSessionStore(url: url).load() == expected)
        var changed = expected
        changed.dayStartHour = 5
        let store = try SQLiteSessionStore(url: url)
        try store.save(changed)
        #expect(try SQLiteSessionStore(url: url).load().dayStartHour == 5)
    }

    private func local(_ value: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = shanghai
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: value)!
    }

    private func day(_ value: String) -> CalendarDay {
        try! CalendarDay(storageValue: value)
    }
}
