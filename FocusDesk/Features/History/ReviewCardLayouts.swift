/**
 * [INPUT]: 依赖 FocusDesign 的间距与 SwiftUI 子视图的固有尺寸。
 * [OUTPUT]: 提供概览宽度常量 ReviewPeriodMetrics 与本期行的两卡布局 ReviewPeriodRowLayout。
 * [POS]: 概览首行的唯一布局。左窄右宽，窄卡固定宽度；放不下时堆叠。
 *        直接按本次布局宽度决定并排，不把几何回写成页面状态。
 *        并排取较高卡片，两卡等高；单列各自收紧。同一宽度复用文字测量。
 *        卡内排版归卡片自己：本期卡用弹性留白把主数字与底部事实分到两端。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum ReviewPeriodMetrics {
    /// 本期卡的固定宽度，可容纳大号累计时长与底部两格事实。
    static let summaryWidth: CGFloat = 252
    /// 每日投入并排时的最小宽度；七个柱位各留约 55 点。
    static let chartMinimumWidth: CGFloat = 420
    /// 柱状图正文高度；本期卡仅在并排时与它等高。
    static let chartHeight: CGFloat = 210
    /// 工作台最小窗口扣除侧栏与页面边距后的内容宽度。
    static let fallbackWidth: CGFloat = 532
    /// 概览内容的最大宽度，超宽窗口不再拉长图表。
    static let maximumWidth: CGFloat = 1_400
    static let sideBySideWidth = summaryWidth + FocusDesign.Space.section + chartMinimumWidth
}

struct ReviewPeriodRowLayout: Layout {
    struct Cache {
        var width: CGFloat?
        var sizes: [CGSize]?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private func isSideBySide(_ width: CGFloat, count: Int) -> Bool {
        count == 2 && width >= ReviewPeriodMetrics.sideBySideWidth
    }

    private func widths(_ width: CGFloat, count: Int) -> [CGFloat] {
        guard isSideBySide(width, count: count) else { return Array(repeating: width, count: count) }
        return [ReviewPeriodMetrics.summaryWidth, width - FocusDesign.Space.section - ReviewPeriodMetrics.summaryWidth]
    }

    private func sizes(_ subviews: Subviews, width: CGFloat, cache: inout Cache) -> [CGSize] {
        if cache.width == width, let sizes = cache.sizes { return sizes }
        let sizes = zip(subviews, widths(width, count: subviews.count)).map { view, width in
            view.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
        cache.width = width
        cache.sizes = sizes
        return sizes
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? ReviewPeriodMetrics.fallbackWidth
        let sizes = sizes(subviews, width: width, cache: &cache)
        let height = isSideBySide(width, count: subviews.count) ? sizes.map(\.height).max() ?? 0
            : sizes.reduce(0) { $0 + $1.height } + CGFloat(max(0, sizes.count - 1)) * FocusDesign.Space.section
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var origin = bounds.origin
        let sideBySide = isSideBySide(bounds.width, count: subviews.count)
        let sizes = sizes(subviews, width: bounds.width, cache: &cache)
        for (index, pair) in zip(subviews, widths(bounds.width, count: subviews.count)).enumerated() {
            let (view, width) = pair
            let height = sideBySide ? bounds.height : sizes[index].height
            view.place(at: origin, anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            if sideBySide { origin.x += width + FocusDesign.Space.section }
            else { origin.y += height + FocusDesign.Space.section }
        }
    }
}
