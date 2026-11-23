/**
 * [INPUT]: 依赖 ReviewRhythm 的片段几何 RhythmSpanGeometry；不构造视图，不读取快照。
 * [OUTPUT]: 验证片段按统计日比例定位、极短片段的最小宽度、指针到片段的距离、最近片段的选取与气泡的水平避让。
 * [POS]: 专注节奏悬停的几何契约。布局、命中与气泡共用同一组数值，这里只验证数值。
 *        片段的数据口径由 ReviewInsightsTests 验证；分类色由 CategoryColorRenderingTests 验证。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("专注节奏片段几何")
struct ReviewRhythmTests {
    /// 时间带宽度，点。
    private let width: CGFloat = 400
    private let dayStart = Date(timeIntervalSinceReferenceDate: 0)
    private var day: DateInterval { DateInterval(start: dayStart, duration: 86_400) }

    /// 以统计日起点之后的小时数构造片段。
    private func span(from start: Double, to end: Double, in interval: DateInterval? = nil) -> RhythmSpanGeometry {
        RhythmSpanGeometry(start: dayStart.addingTimeInterval(start * 3_600), end: dayStart.addingTimeInterval(end * 3_600),
                           in: interval ?? day)
    }

    @Test("起点与长度按统计日比例；统计日变长时比例随实际时长变化")
    func proportions() {
        let morning = span(from: 6, to: 12)
        #expect(morning.start == 0.25 && morning.length == 0.25)
        #expect(morning.minX(in: width) == 100)
        #expect(morning.width(in: width) == 100)
        #expect(morning.midX(in: width) == 150)
        // 夏令时结束日有 25 小时：同样的 6 小时片段占比变小。
        let longDay = DateInterval(start: dayStart, duration: 25 * 3_600)
        let stretched = span(from: 6.25, to: 12.5, in: longDay)
        #expect(stretched.start == 0.25 && stretched.length == 0.25)
    }

    @Test("极短片段宽度不小于最小宽度")
    func minimumWidth() {
        let blink = RhythmSpanGeometry(start: dayStart.addingTimeInterval(6 * 3_600),
                                       end: dayStart.addingTimeInterval(6 * 3_600 + 1), in: day)
        #expect(width * blink.length < RhythmSpanGeometry.minimumWidth)
        #expect(blink.width(in: width) == RhythmSpanGeometry.minimumWidth)
        #expect(blink.midX(in: width) == 100 + RhythmSpanGeometry.minimumWidth / 2)
        let empty = span(from: 6, to: 6)
        #expect(empty.width(in: width) == RhythmSpanGeometry.minimumWidth)
    }

    @Test("指针在片段内距离为 0，两侧为到边缘的距离")
    func distance() {
        let morning = span(from: 6, to: 12)
        for inside in [CGFloat(100), 150, 200] { #expect(morning.distance(from: inside, in: width) == 0) }
        #expect(morning.distance(from: 50, in: width) == 50)
        #expect(morning.distance(from: 230, in: width) == 30)
        #expect(morning.distance(from: 0, in: width) == 100)
        #expect(morning.distance(from: width, in: width) == 200)
    }

    @Test("空行没有最近片段；两段之间取较近的一段，并列取较早的一段")
    func nearest() {
        #expect(RhythmSpanGeometry.nearest([], to: 120, in: width) == nil)
        // 第一段占 100...200，第二段占 300...350。
        let spans = [span(from: 6, to: 12), span(from: 18, to: 21)]
        #expect(RhythmSpanGeometry.nearest(spans, to: 150, in: width) == 0)
        #expect(RhythmSpanGeometry.nearest(spans, to: 320, in: width) == 1)
        #expect(RhythmSpanGeometry.nearest(spans, to: 240, in: width) == 0)
        #expect(RhythmSpanGeometry.nearest(spans, to: 280, in: width) == 1)
        #expect(RhythmSpanGeometry.nearest(spans, to: 250, in: width) == 0, "距离相同取较早的一段")
        #expect(RhythmSpanGeometry.nearest(spans, to: 0, in: width) == 0)
        #expect(RhythmSpanGeometry.nearest(spans, to: width, in: width) == 1)
        #expect(RhythmSpanGeometry.nearest([spans[1]], to: 0, in: width) == 0, "只有一段时始终取它")
    }

    @Test("气泡居中于片段；贴左不小于 0，贴右不超过时间带右缘")
    func bubbleMinX() {
        let bubble: CGFloat = 100
        #expect(RhythmSpanGeometry.bubbleMinX(anchor: 150, bubbleWidth: bubble, in: width) == 100)
        #expect(RhythmSpanGeometry.bubbleMinX(anchor: 20, bubbleWidth: bubble, in: width) == 0)
        #expect(RhythmSpanGeometry.bubbleMinX(anchor: 0, bubbleWidth: bubble, in: width) == 0)
        #expect(RhythmSpanGeometry.bubbleMinX(anchor: 390, bubbleWidth: bubble, in: width) == width - bubble)
        #expect(RhythmSpanGeometry.bubbleMinX(anchor: width, bubbleWidth: bubble, in: width) == width - bubble)
        #expect(RhythmSpanGeometry.bubbleMinX(anchor: 200, bubbleWidth: width + 40, in: width) == 0, "气泡宽于时间带时贴左")
    }
}
