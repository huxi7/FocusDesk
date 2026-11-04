/**
 * [INPUT]: 依赖共享导航、工作区时区与 SessionTimeView 显示时钟。
 * [OUTPUT]: 提供居中的日期入口与翻日组；编辑期间禁用日期切换。
 * [POS]: 系统工具栏提供玻璃背景；入口 ID 随紧凑模式切换，防止旧宽度残留。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewDateNavigator: ToolbarContent {
    @Bindable var controller: SessionController
    @Bindable var navigation: WorkbenchNavigation
    var compact = false
    var disabled = false

    private var timeZone: TimeZone { FocusPresentation.timeZone(for: controller.snapshot) }

    var body: some ToolbarContent {
        ToolbarItem(id: compact ? "history.date.compact" : "history.date.full", placement: .principal) {
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                ReviewDateButton(date: navigation.selectedDate, now: now, timeZone: timeZone, compact: compact) {
                    navigation.showDay($0)
                }
            }.disabled(disabled)
        }
        ToolbarSpacer(.fixed, placement: .principal)
        ToolbarItem(id: compact ? "history.dayNavigation.compact" : "history.dayNavigation.full", placement: .principal) {
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                ReviewDayControls(date: navigation.selectedDate, now: now, timeZone: timeZone) {
                    navigation.showDay($0)
                }
            }.disabled(disabled)
        }
    }
}

struct ReviewDayControls: View {
    let date: Date
    let now: Date
    let timeZone: TimeZone
    let select: (Date) -> Void

    private var calendar: Calendar { TimeMath.calendar(timeZone: timeZone) }
    private var isToday: Bool { calendar.isDate(date, inSameDayAs: now) }

    var body: some View {
        ControlGroup {
            Button("前一天", systemImage: "chevron.left") { shift(-1) }
                .labelStyle(.iconOnly).help("前一天")
                .accessibilityIdentifier("history.previousDay")
            Button("今天") { select(now) }
                .disabled(isToday).help("回到今天")
                .accessibilityIdentifier("history.today")
            Button("后一天", systemImage: "chevron.right") { shift(1) }
                .labelStyle(.iconOnly).disabled(isToday).help("后一天")
                .accessibilityIdentifier("history.nextDay")
        }
        .controlGroupStyle(.navigation)
        .accessibilityIdentifier("history.dateNavigation")
    }

    private func shift(_ days: Int) {
        if let value = calendar.date(byAdding: .day, value: days, to: date) {
            select(min(value, now))
        }
    }
}

struct ReviewDateButton: View {
    let date: Date
    let now: Date
    let timeZone: TimeZone
    var compact = false
    let select: (Date) -> Void
    @ViewState private var showingCalendar = false

    var body: some View {
        Button { showingCalendar.toggle() } label: {
            HStack(spacing: 4) {
                Text(FocusPresentation.dayLabel(date, timeZone: timeZone, format: compact ? "M/d" : "yyyy/M/d"))
                    .monospacedDigit().lineLimit(1).fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down").imageScale(.small)
            }
        }
        .help(FocusPresentation.dayLabel(date, timeZone: timeZone)).accessibilityIdentifier("history.date")
        .accessibilityLabel("选择日期")
        .accessibilityValue(FocusPresentation.dayLabel(date, timeZone: timeZone))
        .popover(isPresented: $showingCalendar, arrowEdge: .bottom) {
            ReviewCalendar(date: date, now: now, timeZone: timeZone, select: select)
        }
    }
}

struct ReviewCalendar: View {
    let date: Date
    let now: Date
    let timeZone: TimeZone
    let select: (Date) -> Void
    @ViewState private var draft: Date

    init(date: Date, now: Date, timeZone: TimeZone, select: @escaping (Date) -> Void) {
        self.date = date
        self.now = now
        self.timeZone = timeZone
        self.select = select
        _draft = State(initialValue: date)
    }

    var body: some View {
        VStack(spacing: 12) {
            DatePicker("日期", selection: $draft, in: ...now, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
                .accessibilityIdentifier("history.calendar")
            Button("今天") {
                draft = now
                select(now)
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16).fixedSize()
        .onChange(of: draft) { _, selected in
            if !TimeMath.calendar(timeZone: timeZone).isDate(date, inSameDayAs: selected) { select(selected) }
        }
        .onChange(of: date) { _, selected in
            if !TimeMath.calendar(timeZone: timeZone).isDate(draft, inSameDayAs: selected) { draft = selected }
        }
        .environment(\.timeZone, timeZone)
        .environment(\.calendar, TimeMath.calendar(timeZone: timeZone))
    }
}
