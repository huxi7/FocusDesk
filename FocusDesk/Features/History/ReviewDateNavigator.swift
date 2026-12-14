/**
 * [INPUT]: 依赖 L10n、共享导航、DayBoundary 的统计日与 SessionTimeView 显示时钟。
 * [OUTPUT]: 提供居中的日期入口与翻日组；编辑期间禁用日期切换。月历按所点公历日期换算统计日。
 * [POS]: 日期入口随窗口密度重新测量；翻日项保持身份，侧栏收放不触发变化。日界前的时刻显示前一统计日。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewDateNavigator: ToolbarContent {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    var compact = false
    var disabled = false

    private var boundary: DayBoundary { DayBoundary(controller.snapshot) }

    var body: some ToolbarContent {
        ToolbarItem(id: compact ? "history.date.compact" : "history.date.full", placement: .principal) {
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                ReviewDateButton(date: navigation.selectedDate, now: now, boundary: boundary, compact: compact) {
                    navigation.showDay($0)
                }
            }.disabled(disabled)
        }
        ToolbarSpacer(.fixed, placement: .principal)
        ToolbarItem(id: "history.dayNavigation", placement: .principal) {
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                ReviewDayControls(date: navigation.selectedDate, now: now, boundary: boundary) {
                    navigation.showDay($0)
                }
            }.disabled(disabled)
        }
    }
}

struct ReviewDayControls: View {
    let date: Date
    let now: Date
    let boundary: DayBoundary
    let select: (Date) -> Void

    private var isToday: Bool { boundary.day(containing: date) == boundary.day(containing: now) }

    var body: some View {
        ControlGroup {
            Button(L10n.text("前一天", "Previous day"), systemImage: "chevron.left") { shift(-1) }
                .labelStyle(.iconOnly).help(L10n.text("前一天", "Previous day"))
                .accessibilityIdentifier("history.previousDay")
            Button(L10n.text("今天", "Today")) { select(now) }
                .disabled(isToday).help(L10n.text("回到今天", "Go to today"))
                .accessibilityIdentifier("history.today")
            Button(L10n.text("后一天", "Next day"), systemImage: "chevron.right") { shift(1) }
                .labelStyle(.iconOnly).disabled(isToday).help(L10n.text("后一天", "Next day"))
                .accessibilityIdentifier("history.nextDay")
        }
        .controlGroupStyle(.navigation)
        .accessibilityIdentifier("history.dateNavigation")
    }

    private func shift(_ days: Int) {
        let target = boundary.start(of: boundary.day(containing: date).adding(days: days))
        select(min(target, now))
    }
}

struct ReviewDateButton: View {
    let date: Date
    let now: Date
    let boundary: DayBoundary
    var compact = false
    let select: (Date) -> Void
    @ViewState private var showingCalendar = false

    /// 统计日起点落在该统计日的公历日期上，按公历格式化即得显示日期。
    private var dayStart: Date { boundary.start(containing: date) }

    var body: some View {
        Button { showingCalendar.toggle() } label: {
            HStack(spacing: 4) {
                Text(FocusPresentation.dayLabel(dayStart, timeZone: boundary.timeZone, format: compact ? "M/d" : "yyyy/M/d"))
                    .monospacedDigit().lineLimit(1).fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down").imageScale(.small)
            }
        }
        .help(FocusPresentation.dayLabel(dayStart, timeZone: boundary.timeZone)).accessibilityIdentifier("history.date")
        .accessibilityLabel(L10n.text("选择日期", "Choose date"))
        .accessibilityValue(FocusPresentation.dayLabel(dayStart, timeZone: boundary.timeZone))
        .popover(isPresented: $showingCalendar, arrowEdge: .bottom) {
            ReviewCalendar(date: date, now: now, boundary: boundary, select: select)
        }
    }
}

struct ReviewCalendar: View {
    let date: Date
    let now: Date
    let boundary: DayBoundary
    let select: (Date) -> Void
    @ViewState private var draft: Date

    init(date: Date, now: Date, boundary: DayBoundary, select: @escaping (Date) -> Void) {
        self.date = date
        self.now = now
        self.boundary = boundary
        self.select = select
        _draft = State(initialValue: boundary.start(containing: date))
    }

    /// 月历可能返回所点日期的午夜；按公历日期换算为统计日起点。与当前统计日相同时不导航。
    static func selection(_ picked: Date, current: Date, boundary: DayBoundary) -> Date? {
        let day = boundary.day(ofCalendarDate: picked)
        return day == boundary.day(containing: current) ? nil : boundary.start(of: day)
    }

    var body: some View {
        VStack(spacing: 12) {
            DatePicker(L10n.text("日期", "Date"), selection: $draft, in: ...boundary.start(containing: now), displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
                .accessibilityIdentifier("history.calendar")
            Button(L10n.text("今天", "Today")) {
                draft = boundary.start(containing: now)
                select(now)
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16).fixedSize()
        .onChange(of: draft) { _, selected in
            if let target = Self.selection(selected, current: date, boundary: boundary) { select(target) }
        }
        .onChange(of: date) { _, selected in
            let start = boundary.start(containing: selected)
            if boundary.day(ofCalendarDate: draft) != boundary.day(containing: start) { draft = start }
        }
        .environment(\.timeZone, boundary.timeZone)
        .environment(\.calendar, boundary.calendar)
    }
}
