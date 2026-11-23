/**
 * [INPUT]: 依赖每日投入图表的刻度与绘制、命中共用几何，本期行的宽度常量与 ReviewPeriodWording 的本期卡文案。
 * [OUTPUT]: 验证空记录、超长统计日、窄宽窗口下的刻度、柱子边界与日期命中；
 *           验证目标线进入纵轴、目标数值标签的让位规则、悬停高亮带与气泡位置、并排门槛、
 *           本期卡天数一格、同期比较的文案、两根对照横条的比例与空时段文案。
 * [POS]: 概览首行的行为契约。数据口径由 ReviewInsightsTests 与 TimeMathTests 验证；
 *        目标是否可比由 FocusHistoryTests 验证。离屏位图需要 FOCUSDESK_RENDER_DIR。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("每日投入图表")
@MainActor
struct ReviewDailyChartTests {
    @Test("空记录保留半小时刻度，长日保留全部投入和顶部余量")
    func scaleKeepsEveryDurationVisible() {
        for (hours, tick, ceiling) in [(0.0, 0.5, 0.5), (0.2, 0.5, 0.5), (3.0, 1.0, 3.0),
                                       (5.0, 2.0, 6.0), (9.0, 3.0, 9.0), (25.0, 7.0, 28.0)] {
            let scale = DailyReviewChart.Scale(totals: [hours * 3_600])
            #expect(scale.tick == tick && scale.ceiling == ceiling)
            #expect(scale.maximum > hours && scale.ticks.first == 0 && scale.ticks.last == ceiling)
        }
        #expect(DailyReviewChart.axisLabel(0.5) == "30分")
        #expect(DailyReviewChart.axisLabel(2.5) == "2.5时")
    }

    @Test("七个日期槽位与柱子使用相同坐标，纵轴和日期标签不响应点击")
    func geometryKeepsBarsAndHitAreasAligned() {
        for width in [CGFloat(120), 252, 420, 532, 1_100] {
            let geometry = DailyReviewChart.Geometry(size: CGSize(width: width, height: 210), count: 7)
            for index in 0..<7 {
                let bar = geometry.bar(index: index, hours: Double(index + 1), maximum: 8)
                #expect(bar.minX >= geometry.plot.minX && bar.maxX <= geometry.plot.maxX + 0.001)
                #expect(bar.minY >= geometry.plot.minY && bar.maxY == geometry.plot.maxY)
                #expect(geometry.index(at: CGPoint(x: bar.midX, y: geometry.plot.midY)) == index)
                #expect(abs(bar.midX - geometry.center(index)) < 0.001)
            }
            #expect(geometry.index(at: CGPoint(x: geometry.plot.maxX + 1, y: geometry.plot.midY)) == nil)
            #expect(geometry.index(at: CGPoint(x: geometry.plot.midX, y: geometry.plot.maxY + 1)) == nil)
            #expect(geometry.index(at: .zero) == nil)
        }
        let zero = DailyReviewChart.Geometry(size: .zero, count: 7)
        #expect(zero.index(at: .zero) == nil)
    }

    @Test("纵轴始终容纳目标；目标标签附近的刻度文字让位，网格线保留")
    func scaleAlwaysContainsGoal() {
        let slow = DailyReviewChart.Scale(totals: [3_600], goal: 6 * 3_600)
        #expect(slow.goal == 6 && slow.ceiling == 6 && slow.maximum > 6, "投入远低于目标时目标线仍在图内")
        #expect(slow.ticks == [0, 2, 4, 6] && slow.labeledTicks == [0, 2, 4], "目标落在刻度上，由强调色的目标数值取代该刻度文字")
        #expect(DailyReviewChart.axisLabel(6) == "6时" && DailyReviewChart.axisLabel(6.5) == "6.5时", "目标数值与刻度同格式")

        let between = DailyReviewChart.Scale(totals: [5.5 * 3_600], goal: 5 * 3_600)
        #expect(between.ticks == [0, 2, 4, 6] && between.labeledTicks == [0, 2, 4, 6], "目标与相邻刻度相隔半格，文字都保留")

        let near = DailyReviewChart.Scale(totals: [9 * 3_600], goal: 6.5 * 3_600)
        #expect(near.ticks == [0, 3, 6, 9] && near.labeledTicks == [0, 3, 9], "相距不足 0.4 格的刻度文字让位")

        let high = DailyReviewChart.Scale(totals: [9 * 3_600], goal: 6 * 3_600)
        #expect(high.ceiling == 9, "投入高于目标时刻度由投入决定")

        let none = DailyReviewChart.Scale(totals: [5 * 3_600])
        #expect(none.goal == nil && none.labeledTicks == none.ticks)
        #expect(DailyReviewChart.Scale(totals: [3_600], goal: 0).goal == nil, "零目标不画线")
    }

    @Test("悬停高亮带覆盖整列，气泡悬在柱顶上方且留在卡片内")
    func hoverGeometryStaysInsideCard() {
        let bubble = CGSize(width: 96, height: 26)
        for width in [CGFloat(396), 532, 1_100] {
            let geometry = DailyReviewChart.Geometry(size: CGSize(width: width, height: ReviewPeriodMetrics.chartHeight), count: 7)
            for index in 0..<7 {
                let column = geometry.column(index)
                #expect(column.minY == 0 && column.maxY == geometry.size.height, "高亮带从图表顶延伸到日期标签底")
                #expect(abs(column.midX - geometry.center(index)) < 0.001)
                #expect(column.minX >= 0 && column.maxX <= geometry.plot.maxX)
                if index > 0 { #expect(column.minX > geometry.column(index - 1).maxX, "相邻高亮带不相接") }
                for hours in [0.25, 3.0, 6.0] {
                    let bar = geometry.bar(index: index, hours: hours, maximum: 6 * 1.12)
                    let frame = geometry.bubbleFrame(above: bar, size: bubble)
                    #expect(frame.size == bubble)
                    let allowance = DailyReviewChart.Geometry.bubbleGap
                    #expect(frame.minX >= -allowance && frame.maxX <= width + allowance, "左右越出不超过许可距离")
                    #expect(frame.minY >= -allowance, "上缘越出不超过许可距离")
                    #expect(allowance < FocusDesign.Space.card, "越出后仍在卡片内边距之内")
                    #expect(frame.maxY <= bar.minY + 0.5, "气泡不遮挡柱顶：\(hours) 小时")
                    if index > 0 && index < 6 { #expect(abs(frame.midX - bar.midX) < 0.001, "中间各列气泡居中于柱子") }
                }
            }
        }
    }

    @Test("真实气泡的固有高度不超过满刻度柱顶上方的空间")
    func bubbleFitsAboveTallestBar() {
        _ = NSApplication.shared
        let size = NSHostingView(rootView: ReviewDailyChartBubble(duration: "23 小时 59 分")).fittingSize
        let geometry = DailyReviewChart.Geometry(size: CGSize(width: 396, height: ReviewPeriodMetrics.chartHeight), count: 7)
        let scale = DailyReviewChart.Scale(totals: [6 * 3_600], goal: 6 * 3_600)
        let bar = geometry.bar(index: 3, hours: 6, maximum: scale.maximum)
        #expect(size.height > 20 && size.width > 60 && size.width < 160)
        #expect(geometry.bubbleFrame(above: bar, size: size).maxY <= bar.minY + 0.5, "满刻度的柱子也不被气泡遮挡")
    }

    @Test("读屏文案在达到可比目标时说明，目标不可比时不提")
    func spokenLabelMentionsGoal() {
        let label = DailyReviewChart.DayLabels(key: "2026-11-12", isToday: false, weekday: "周四", date: "11/12",
                                               fullDate: "11月12日 星期四", duration: "6 小时")
        #expect(DailyReviewChart.spokenLabel(label, total: 6 * 3_600, goal: 6 * 3_600) == "11月12日 星期四，6 小时，达到目标")
        #expect(DailyReviewChart.spokenLabel(label, total: 5 * 3_600, goal: 6 * 3_600) == "11月12日 星期四，6 小时")
        #expect(DailyReviewChart.spokenLabel(label, total: 6 * 3_600, goal: nil) == "11月12日 星期四，6 小时")
    }

    @Test("并排门槛为窄卡加图表最小宽度，最小窗口单列")
    func periodRowThreshold() {
        #expect(ReviewPeriodMetrics.sideBySideWidth == 696)
        #expect(ReviewPeriodMetrics.fallbackWidth < ReviewPeriodMetrics.sideBySideWidth, "最小窗口单列")
    }

    @Test("目标可比时数达到目标的天数，不可比时数有记录的天数；分母是已到的天数，未来日不计")
    func periodWordingCountsDays() {
        let day = Date(timeIntervalSinceReferenceDate: 0)
        let days = [6.5, 6.0, 3.0, 0, 0].enumerated().map { index, hours in
            ReviewDay(date: day.addingTimeInterval(Double(index) * 86_400), total: hours * 3_600, categories: [], isFuture: index == 4)
        }
        let reached = ReviewPeriodWording.days(days, goal: 6 * 3_600)
        #expect(reached.title == "达标")
        #expect(reached.value == "2 / 4 天", "恰好等于目标算达到")
        #expect(reached.help == "已到 4 天，其中 2 天达到当前每日目标。")
        let active = ReviewPeriodWording.days(days, goal: nil)
        #expect(active.title == "有记录")
        #expect(active.value == "3 / 4 天")
        #expect(active.help == "已到 4 天，其中 3 天有专注记录。")
        #expect(ReviewPeriodWording.days(days, goal: 0) == active, "零目标不可比")
    }

    @Test("同期比较用箭头给方向；持平与无可比数据没有箭头，读屏文字写出增减")
    func periodWordingComparesWithPrevious() {
        let more = ReviewPeriodWording.comparison(total: 110, previous: 100)
        #expect(more.symbol == "arrow.up")
        #expect(more.text == "10% 较上一同期")
        #expect(more.spoken == "较上一同期增加 10%")
        let less = ReviewPeriodWording.comparison(total: 90, previous: 100)
        #expect(less.symbol == "arrow.down")
        #expect(less.text == "10% 较上一同期")
        #expect(less.spoken == "较上一同期减少 10%")
        let none = ReviewPeriodWording.comparison(total: 100, previous: 0)
        #expect(none.symbol == nil)
        #expect(none.text == "上一同期无记录")
        let flat = ReviewPeriodWording.comparison(total: 100.2, previous: 100)
        #expect(flat.symbol == nil)
        #expect(flat.text == "与上一同期基本持平")
    }

    @Test("对照横条共用刻度：较大的一方占满，另一方按比例；都为零时都不画")
    func periodBarsShareOneScale() {
        let less = ReviewPeriodWording.barFractions(total: 1_800, previous: 3_600)
        #expect(less.current == 0.5 && less.previous == 1)
        let more = ReviewPeriodWording.barFractions(total: 3_600, previous: 900)
        #expect(more.current == 1 && more.previous == 0.25)
        let first = ReviewPeriodWording.barFractions(total: 3_600, previous: 0)
        #expect(first.current == 1 && first.previous == 0, "上一同期无记录时只画本期")
        let none = ReviewPeriodWording.barFractions(total: 0, previous: 0)
        #expect(none.current == 0 && none.previous == 0)
    }

    @Test("空时段文案：所选分类无记录而其他分类有记录时写出分类名并提供回到全部分类")
    func emptyWordingNamesTheFilter() {
        let filtered = ReviewEmptyWording.value(filterName: "英语", hasRecordsOutsideFilter: true, previousTotal: 3_600)
        #expect(filtered == .init(title: "「英语」在这一时段没有记录", detail: "其他分类在这一时段有记录。", offersAllCategories: true))
        let empty = ReviewEmptyWording.value(filterName: nil, hasRecordsOutsideFilter: false, previousTotal: 0)
        #expect(empty == .init(title: "这一时段没有记录", detail: nil, offersAllCategories: false))
        let previous = ReviewEmptyWording.value(filterName: nil, hasRecordsOutsideFilter: false, previousTotal: 5_400)
        #expect(previous.detail == "上一同期专注 1 小时 30 分。" && !previous.offersAllCategories)
        let scoped = ReviewEmptyWording.value(filterName: "英语", hasRecordsOutsideFilter: false, previousTotal: 1_800)
        #expect(scoped.title == "这一时段没有记录" && scoped.detail == "上一同期「英语」专注 30 分钟。")
    }

    @Test("渲染概览首行的常态与悬停态", .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderPeriodRow() throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"]))
        let now = testDate("2026-11-13T12:00:00Z")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: .gmt)
        snapshot.dailyGoal = DailyGoal()
        let hours = [5.2, 6.0, 3.4, 0, 6.6, 4.1, 2.3]
        snapshot.sessions = hours.enumerated().compactMap { index, value in
            guard value > 0 else { return nil }
            let start = testDate("2026-11-07T08:00:00Z").addingTimeInterval(Double(index) * 86_400)
            return endedSession(start: start, end: start.addingTimeInterval(value * 3_600))
        }
        let summary = ReviewSummary(snapshot: snapshot, period: .recent, filter: .all, now: now)
        for (name, hover, goal, scheme) in [("idle", nil as Int?, 6.0 * 3_600 as TimeInterval?, ColorScheme.light),
                                            ("hover", 4, 6.0 * 3_600, .light), ("hover-first", 0, 6.0 * 3_600, .dark),
                                            ("hover-goal", 1, 6.0 * 3_600, .light), ("no-goal", 2, nil, .light)] {
            let content = GroupBox {
                DailyReviewChart(days: summary.days, goal: goal, boundary: DayBoundary(snapshot), now: now,
                                 initialHover: hover) { _ in }
                    .frame(height: ReviewPeriodMetrics.chartHeight)
            } label: { Text("每日投入").font(FocusDesign.sectionTitle) }
                .groupBoxStyle(FocusGroupBoxStyle())
                .frame(width: 444).padding(24)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, scheme)
            let hosting = NSHostingView(rootView: content)
            hosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
            hosting.layoutSubtreeIfNeeded()
            let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            try #require(bitmap.representation(using: .png, properties: [:]))
                .write(to: output.appendingPathComponent("daily-chart-\(name).png"))
        }
    }
}
