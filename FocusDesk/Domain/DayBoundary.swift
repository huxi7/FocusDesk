/**
 * [INPUT]: 依赖 L10n、Foundation 公历、TimeMath.calendar 与工作区快照的统计时区和日界小时。
 * [OUTPUT]: 提供按年月日排序的公历日期、统计日归属和区间，以及精确到分钟的墙上钟点反解。
 * [POS]: Domain 唯一的“天”定义。统计、目标、倒计时、记录导航与备份文件名都经由它求统计日；钟点计算仍用 TimeMath.calendar。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

struct CalendarDay: Codable, Hashable, Comparable, Sendable {
    var year: Int
    var month: Int
    var day: Int

    init(_ date: Date, timeZone: TimeZone) {
        let parts = TimeMath.calendar(timeZone: timeZone).dateComponents([.year, .month, .day], from: date)
        year = parts.year ?? 2001
        month = parts.month ?? 1
        day = parts.day ?? 1
    }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    var storageValue: String { String(format: "%04d-%02d-%02d", year, month, day) }

    init(storageValue: String) throws {
        let parts = storageValue.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { throw FocusDeskError.invalid(L10n.text("日期格式无效。", "Invalid date format.")) }
        self.init(year: parts[0], month: parts[1], day: parts[2])
        guard isValid else { throw FocusDeskError.invalid(L10n.text("日期不存在。", "This date doesn’t exist.")) }
    }

    func date(in timeZone: TimeZone) -> Date {
        TimeMath.calendar(timeZone: timeZone).date(from: DateComponents(year: year, month: month, day: day))
            ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    var isValid: Bool {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return false }
        let zone = TimeZone(secondsFromGMT: 0)!
        return CalendarDay(date(in: zone), timeZone: zone) == self
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    func days(until other: CalendarDay) -> Int {
        let zone = TimeZone(secondsFromGMT: 0)!
        return TimeMath.calendar(timeZone: zone).dateComponents([.day], from: date(in: zone), to: other.date(in: zone)).day ?? 0
    }

    /// 纯公历加减，不受时区和夏令时影响。
    func adding(days: Int) -> CalendarDay {
        let zone = TimeZone(secondsFromGMT: 0)!
        let start = date(in: zone)
        return CalendarDay(TimeMath.calendar(timeZone: zone).date(byAdding: .day, value: days, to: start) ?? start, timeZone: zone)
    }

    /// 距所在周周一的天数；周从周一开始。
    var daysSinceMonday: Int {
        let zone = TimeZone(secondsFromGMT: 0)!
        return (TimeMath.calendar(timeZone: zone).component(.weekday, from: date(in: zone)) + 5) % 7
    }
}

/// 统计日界：统计日 D 覆盖 [D 的 H:00, D+1 的 H:00)，H 取 0…6 的整点，默认 4。
/// 业务代码求统计日一律经由此类型，不直接调用 startOfDay 或 dateInterval(of: .day)。
struct DayBoundary: Sendable {
    static let defaultStartHour = 4
    static let startHours = 0...6

    let timeZone: TimeZone
    let startHour: Int
    /// 统计时区的公历，供统计日内的钟点计算使用。
    let calendar: Calendar

    init(timeZone: TimeZone, startHour: Int) {
        self.timeZone = timeZone
        // SnapshotValidator 在保存与导入边界拒绝越界值；这里只防御未经校验的输入。
        self.startHour = min(max(startHour, Self.startHours.lowerBound), Self.startHours.upperBound)
        calendar = TimeMath.calendar(timeZone: timeZone)
    }

    init(_ snapshot: WorkspaceSnapshot) {
        self.init(timeZone: TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current, startHour: snapshot.dayStartHour)
    }

    /// 统计日起点：该公历日期的 H:00；该时刻不存在时取其后第一个有效时刻。
    func start(of day: CalendarDay) -> Date { instant(hour: startHour, on: day) }

    /// 公历日期上墙上时间首次到达 hour:minute 的时刻；缺口取跳变瞬间，重复钟点取第一次。
    /// minute 默认 0，统计日界继续沿用整点调用。
    /// 不用 bySettingHour：半小时跳时下它会返回次日同一钟点。
    func instant(hour: Int, minute: Int = 0, on day: CalendarDay) -> Date {
        // 正午在各时区都存在；由它求当日零点，避开在午夜切换夏令时的时区。
        let noon = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12))
            ?? day.date(in: timeZone)
        let midnight = calendar.startOfDay(for: noon)
        guard hour != 0 || minute != 0 else { return midnight }
        let nextMidnight = calendar.startOfDay(for: noon.addingTimeInterval(24 * 3600))
        // 把钟点按 UTC 记作墙上时间，用当日可能出现的偏移逐一反解，只保留偏移自洽的时刻。
        let wall = Self.utc.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: hour, minute: minute)) ?? noon
        let offsets = Set([midnight, noon, nextMidnight.addingTimeInterval(-1)].map(timeZone.secondsFromGMT(for:)))
        let solutions = offsets.compactMap { offset -> Date? in
            let candidate = wall.addingTimeInterval(-TimeInterval(offset))
            return timeZone.secondsFromGMT(for: candidate) == offset ? candidate : nil
        }
        // 无自洽解说明该钟点落在跳时缺口内；缺口结束的跳变瞬间就是其后第一个有效时刻。
        // 午夜本身处在缺口末端时，也纳入该跳变，覆盖 00:mm 的缺失钟点。
        return solutions.min() ?? timeZone.nextDaylightSavingTimeTransition(after: midnight.addingTimeInterval(-1)) ?? wall
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    func day(containing date: Date) -> CalendarDay {
        let day = CalendarDay(date, timeZone: timeZone)
        return date < start(of: day) ? day.adding(days: -1) : day
    }

    /// 左闭右开；夏令时日按真实时长为 23 或 25 小时。
    func interval(of day: CalendarDay) -> DateInterval {
        DateInterval(start: start(of: day), end: start(of: day.adding(days: 1)))
    }

    func interval(containing date: Date) -> DateInterval { interval(of: day(containing: date)) }

    /// 表示“某一天”的 Date 取该统计日起点，按公历格式化即得正确日期。
    func start(containing date: Date) -> Date { start(of: day(containing: date)) }

    /// 月历等日期控件按公历日期取值，常返回该日午夜。按所点日期换算，不能按时刻归属统计日。
    func day(ofCalendarDate date: Date) -> CalendarDay { CalendarDay(date, timeZone: timeZone) }
}
