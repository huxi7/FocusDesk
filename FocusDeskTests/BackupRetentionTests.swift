/**
 * [INPUT]: 依赖 BackupRetention 与 CalendarDay，不读写文件。
 * [OUTPUT]: 验证按日 7、按周 4、按月 12 的并集保留与边界。
 * [POS]: 备份轮换的纯计算验收；文件删除时机由 BackupTests 覆盖。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("备份分级保留")
struct BackupRetentionTests {
    @Test("文件很少或长期不用时全部保留")
    func sparseHistoryKeepsEverything() {
        let days = [day("2024-03-01"), day("2024-03-02"), day("2025-07-15"), day("2026-11-09"), day("2026-11-09")]
        #expect(BackupRetention.keptDays(days) == Set(days))
    }

    @Test("一年连续备份保留最近 7 天、4 周与 12 个月的最新一份")
    func oneYearOfDailyBackups() {
        let days = consecutive(from: "2025-11-01", through: "2026-11-09")
        let expected = Set([
            "2025-12-31", "2026-01-31", "2026-02-28", "2026-03-31", "2026-04-30", "2026-05-31",
            "2026-06-30", "2026-07-31", "2026-08-31", "2026-09-30", "2026-10-25", "2026-10-31",
            "2026-11-01", "2026-11-03", "2026-11-04", "2026-11-05", "2026-11-06", "2026-11-07",
            "2026-11-08", "2026-11-09"
        ].map(day))
        let kept = BackupRetention.keptDays(days)
        #expect(kept == expected)
        #expect(kept.count <= 23)
    }

    @Test("跨年 ISO 周视为同一周，不额外占用周名额")
    func isoWeekSpansTheYearBoundary() {
        // 2026-12-31 与 2027-01-02 同属 2026 年第 53 周；按自然年拆周会挤掉 12-16。
        let days = ["2026-12-09", "2026-12-16", "2026-12-23", "2026-12-31", "2027-01-02"].map(day)
            + consecutive(from: "2027-01-04", through: "2027-01-10")
        let kept = BackupRetention.keptDays(days)
        #expect(Set(days).subtracting(kept) == [day("2026-12-09")])
        #expect(kept.contains(day("2026-12-16")))
        #expect(kept.contains(day("2027-01-02")))
    }

    @Test("空缺月份不占名额，按有备份的月份计数")
    func missingMonthsDoNotConsumeSlots() {
        let days = [2024, 2025, 2026].flatMap { year in
            [1, 3, 5, 7, 9, 11].map { CalendarDay(year: year, month: $0, day: 1) }
        }
        let kept = BackupRetention.keptDays(days)
        #expect(kept.count == 12)
        #expect(kept.allSatisfy { $0.year >= 2025 })
    }

    private func day(_ value: String) -> CalendarDay {
        try! CalendarDay(storageValue: value)
    }

    private func consecutive(from start: String, through end: String) -> [CalendarDay] {
        let zone = TimeZone(secondsFromGMT: 0)!
        let calendar = TimeMath.calendar(timeZone: zone)
        let first = day(start).date(in: zone)
        let last = day(end)
        var result: [CalendarDay] = []
        var offset = 0
        while let date = calendar.date(byAdding: .day, value: offset, to: first),
              CalendarDay(date, timeZone: zone) <= last {
            result.append(CalendarDay(date, timeZone: zone))
            offset += 1
        }
        return result
    }
}
