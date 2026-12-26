/**
 * [INPUT]: 依赖 L10n、SwiftUI、Domain 值类型、SessionController 与 CategoryMenuLabel 的色点选项。
 * [OUTPUT]: 提供日期和时长格式、补记默认时段、分类选择按钮与错误提示；主线程按语言、时区和格式复用日历格式器。
 *           分类选择器提供独立按钮与菜单内选项，共用色点与归档范围。
 * [POS]: Features 的显示边界；时间事实仍由 Domain 计算。统计日经由 DayBoundary，片段起止按真实钟点显示。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum FocusPresentation {
    static func timeZone(for snapshot: WorkspaceSnapshot) -> TimeZone {
        TimeZone(identifier: snapshot.timeZoneIdentifier) ?? .current
    }

    static func categoryName(_ id: UUID?, in snapshot: WorkspaceSnapshot) -> String {
        snapshot.categories.first { $0.id == id }?.name ?? L10n.text("未分类", "Uncategorized")
    }

    private struct StyleFormat: Hashable {
        let language: AppLanguage
        let timeZone: TimeZone
        let dateStyle: UInt
        let timeStyle: UInt
    }

    @MainActor private static var styledFormatters: [StyleFormat: DateFormatter] = [:]

    @MainActor
    private static func styledFormatter(timeZone: TimeZone, date: DateFormatter.Style, time: DateFormatter.Style) -> DateFormatter {
        let key = StyleFormat(language: .current, timeZone: timeZone, dateStyle: date.rawValue, timeStyle: time.rawValue)
        if let cached = styledFormatters[key] { return cached }
        let formatter = DateFormatter()
        formatter.locale = key.language.locale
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
        case .running: L10n.text("正在专注", "Focusing")
        case .paused: L10n.text("已暂停", "Paused")
        case .ended: L10n.text("已结束", "Ended")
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
    var inline = false

    private var choices: [CategoryRecord] {
        categories.filter { !$0.isArchived || $0.id == selection }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var selectedTitle: String {
        guard let category = categories.first(where: { $0.id == selection }) else { return L10n.text("未分类", "Uncategorized") }
        return category.name + (category.isArchived ? L10n.text("（已归档）", " (archived)") : "")
    }

    var body: some View {
        let picker = Picker(L10n.text("分类", "Category"), selection: $selection) {
            CategoryMenuLabel(L10n.text("未分类", "Uncategorized"), token: nil).tag(Optional<UUID>.none)
            ForEach(choices) { category in
                CategoryMenuLabel(category.name + (category.isArchived ? L10n.text("（已归档）", " (archived)") : ""), token: category.colorToken)
                    .tag(Optional(category.id))
            }
        }
        if inline {
            picker.pickerStyle(.inline)
        } else {
            picker.pickerStyle(.menu)
                .buttonStyle(.bordered)
                .labelsHidden()
                .help(L10n.text("选择分类", "Choose a category"))
                .accessibilityLabel(L10n.text("分类", "Category"))
                .accessibilityValue(selectedTitle)
                .accessibilityIdentifier("session.category")
        }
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
                Button(L10n.text("关闭错误提示", "Dismiss error"), systemImage: "xmark") {
                    controller.errorMessage = nil
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(L10n.text("关闭错误提示", "Dismiss error"))
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("action.error")
        }
    }
}

extension FocusPresentation {
    private struct DayFormat: Hashable {
        let language: AppLanguage
        let timeZone: TimeZone
        let pattern: String
    }

    @MainActor private static var dayFormatters: [DayFormat: DateFormatter] = [:]

    static func shortDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes == 0 { return seconds > 0 ? L10n.text("不足 1 分钟", "<1 min") : L10n.text("0 分钟", "0 min") }
        if minutes < 60 { return L10n.text("\(minutes) 分钟", "\(minutes) min") }
        return minutes % 60 == 0 ? L10n.text("\(minutes / 60) 小时", "\(minutes / 60)h") : L10n.text("\(minutes / 60) 小时 \(minutes % 60) 分", "\(minutes / 60)h \(minutes % 60)m")
    }

    private static func englishPattern(_ pattern: String) -> String {
        switch pattern {
        case "M月d日 EEEE": "EEEE, MMM d"
        case "M月d日 EEE": "EEE, MMM d"
        case "M月d日": "MMM d"
        case "yyyy年M月d日": "MMM d, yyyy"
        case "yyyy/M/d": "M/d/yyyy"
        case "yyyy/M/d HH:mm": "M/d/yyyy HH:mm"
        default: pattern
        }
    }

    @MainActor
    static func dayLabel(_ date: Date, timeZone: TimeZone, format: String = "M月d日 EEEE") -> String {
        let key = DayFormat(language: .current, timeZone: timeZone, pattern: format)
        if let formatter = dayFormatters[key] { return formatter.string(from: date) }
        let formatter = DateFormatter()
        formatter.locale = key.language.locale
        formatter.timeZone = timeZone
        formatter.dateFormat = key.language == .english ? englishPattern(format) : format
        dayFormatters[key] = formatter
        return formatter.string(from: date)
    }
}
