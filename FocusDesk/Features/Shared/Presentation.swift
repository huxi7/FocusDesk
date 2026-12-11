/**
 * [INPUT]: 依赖 SwiftUI、Domain 值类型、SessionController 与 CategoryMenuLabel 的色点选项。
 * [OUTPUT]: 提供日期和时长格式、补记默认时段、分类选择按钮与错误提示；主线程按时区和格式复用日历格式器。
 *           分类选择按钮的当前值与每个选项都带分类色点。
 * [POS]: Features 的显示边界；时间事实仍由 Domain 计算。统计日经由 DayBoundary，片段起止按真实钟点显示。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum FocusPresentation {
    static func timeZone(for snapshot: WorkspaceSnapshot) -> TimeZone {
        TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current
    }

    static func categoryName(_ id: UUID?, in snapshot: WorkspaceSnapshot) -> String {
        snapshot.categories.first { $0.id == id }?.name ?? "未分类"
    }

    private struct StyleFormat: Hashable {
        let timeZone: TimeZone
        let dateStyle: UInt
        let timeStyle: UInt
    }

    @MainActor private static var styledFormatters: [StyleFormat: DateFormatter] = [:]

    @MainActor
    private static func styledFormatter(timeZone: TimeZone, date: DateFormatter.Style, time: DateFormatter.Style) -> DateFormatter {
        let key = StyleFormat(timeZone: timeZone, dateStyle: date.rawValue, timeStyle: time.rawValue)
        if let cached = styledFormatters[key] { return cached }
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.timeZone = timeZone
        formatter.dateStyle = date
        formatter.timeStyle = time
        styledFormatters[key] = formatter
        return formatter
    }

    @MainActor
    static func date(_ value: Date, timeZone: TimeZone, time: Bool = false) -> String {
        styledFormatter(timeZone: timeZone, date: .medium, time: time ? .medium : .none).string(from: value)
    }

    @MainActor
    static func time(_ value: Date, timeZone: TimeZone) -> String {
        styledFormatter(timeZone: timeZone, date: .none, time: .medium).string(from: value)
    }

    @MainActor
    static func range(_ start: Date, _ end: Date, timeZone: TimeZone) -> String {
        let calendar = TimeMath.calendar(timeZone: timeZone)
        if calendar.isDate(start, inSameDayAs: end) {
            return "\(date(start, timeZone: timeZone))  \(time(start, timeZone: timeZone)) — \(time(end, timeZone: timeZone))"
        }
        return "\(date(start, timeZone: timeZone, time: true)) — \(date(end, timeZone: timeZone, time: true))"
    }

    static func status(_ status: SessionStatus) -> String {
        switch status {
        case .running: "正在专注"
        case .paused: "已暂停"
        case .ended: "已结束"
        }
    }

    /// 补记默认时段：当天取 now 前 25 分钟且不早于日界；其他统计日取当日 09:00 起 25 分钟。
    static func initialRange(on date: Date, now: Date, boundary: DayBoundary) -> TimeRange {
        let day = boundary.day(containing: date)
        if day == boundary.day(containing: now) {
            return TimeRange(start: max(boundary.start(of: day), now.addingTimeInterval(-1_500)), end: now)
        }
        let dayStart = boundary.start(of: day)
        let start = boundary.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dayStart) ?? dayStart
        return TimeRange(start: start, end: start.addingTimeInterval(1_500))
    }
}

struct CategoryPicker: View {
    @Binding var selection: UUID?
    let categories: [CategoryRecord]

    private var choices: [CategoryRecord] {
        categories.filter { !$0.isArchived || $0.id == selection }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var selectedTitle: String {
        guard let category = categories.first(where: { $0.id == selection }) else { return "未分类" }
        return category.name + (category.isArchived ? "（已归档）" : "")
    }

    var body: some View {
        Picker("分类", selection: $selection) {
            CategoryMenuLabel("未分类", token: nil).tag(Optional<UUID>.none)
            ForEach(choices) { category in
                CategoryMenuLabel(category.name + (category.isArchived ? "（已归档）" : ""), token: category.colorToken)
                    .tag(Optional(category.id))
            }
        }
        .pickerStyle(.menu)
        .buttonStyle(.bordered)
        .labelsHidden()
        .help("选择分类")
        .accessibilityLabel("分类")
        .accessibilityValue(selectedTitle)
        .accessibilityIdentifier("session.category")
    }
}

struct ControllerErrorNotice: View {
    @Bindable var controller: SessionController

    var body: some View {
        if let message = controller.errorMessage {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("关闭错误提示", systemImage: "xmark") {
                    controller.errorMessage = nil
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("关闭错误提示")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("action.error")
        }
    }
}

extension FocusPresentation {
    private struct DayFormat: Hashable {
        let timeZone: TimeZone
        let pattern: String
    }

    @MainActor private static var dayFormatters: [DayFormat: DateFormatter] = [:]

    static func shortDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes == 0 { return seconds > 0 ? "不足 1 分钟" : "0 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        return minutes % 60 == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(minutes % 60) 分"
    }

    @MainActor
    static func dayLabel(_ date: Date, timeZone: TimeZone, format: String = "M月d日 EEEE") -> String {
        let key = DayFormat(timeZone: timeZone, pattern: format)
        if let formatter = dayFormatters[key] { return formatter.string(from: date) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        dayFormatters[key] = formatter
        return formatter.string(from: date)
    }
}
