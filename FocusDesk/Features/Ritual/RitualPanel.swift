/**
 * [INPUT]: 依赖 L10n 的中英文文案、RitualSummary 的事实、RitualWording 的文案与分类行、HeroDuration 的大号时长、
 *          CategoryColor 与 CategoryLabel 的分类色、FocusDesign 的浮窗间距。
 * [OUTPUT]: 提供日结束仪式面板的内容 RitualPanel，宽 360 点。
 * [POS]: Ritual 的仪式内容。只接收事实值与一个收束回调，不依赖宿主与控制器，开发预览可直接装入。
 *        面板没有输入：仪式只收束当天。关闭与主按钮共用收束回调，关闭即完成。
 *        缺席的事实整行不出现，未达成时只是没有满环与对勾。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct RitualPanel: View {
    /// 与日常浮窗同宽。
    static let width: CGFloat = 360

    let summary: RitualSummary
    /// 关闭、回车与主按钮都调用它。
    let complete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.group) {
            header
            hero
            let rows = RitualWording.shareRows(summary)
            if !rows.isEmpty { RitualComposition(rows: rows) }
            closing
        }
        .padding(FocusDesign.PanelSpace.edge)
        .frame(width: Self.width)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ritual.panel")
    }

    // MARK: - 日期与关闭

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.control) {
            Text(RitualWording.dateTitle(summary.day)).font(.headline)
                .accessibilityIdentifier("ritual.date")
            if let note = RitualWording.makeupNote(summary) {
                Text(note).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: FocusDesign.Space.control)
            Button(L10n.text("关闭", "Close"), systemImage: "xmark", action: complete)
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help(L10n.text("关闭", "Close")).accessibilityIdentifier("ritual.close")
        }
    }

    // MARK: - 时长、当天的独特事实与进度环

    private var hero: some View {
        HStack(alignment: .center, spacing: FocusDesign.PanelSpace.row) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                Text(HeroDuration.styled(TimeMath.formatDuration(summary.total)))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityLabel(L10n.text("专注时长", "Focus time"))
                    .accessibilityValue(TimeMath.formatDuration(summary.total))
                    .accessibilityIdentifier("ritual.total")
                if let facts {
                    Text(facts).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ritual.facts")
                }
                if let record = RitualWording.record(summary) {
                    Label(record, systemImage: "trophy.fill")
                        .font(.callout.weight(.medium)).foregroundStyle(.tint)
                        .padding(.top, FocusDesign.Space.tight)
                        .accessibilityIdentifier("ritual.record")
                }
            }
            Spacer(minLength: 0)
            if let progress = summary.progress { RitualProgressRing(progress: progress) }
        }
    }

    /// 与前一天的差和连续天数同属次要事实，并成一行；都缺席时整行不出现。
    private var facts: String? {
        let parts = [RitualWording.delta(summary), RitualWording.streak(summary)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - 收束

    private var closing: some View {
        Button(action: complete) {
            Label(RitualWording.actionTitle(summary), systemImage: "checkmark").frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large).buttonBorderShape(.capsule)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("ritual.complete")
    }
}

// MARK: - 进度环

/// 目标范围内的进度。达成时是满环加对勾；未达成时只画到当前位置，环内留空，不写百分比。
private struct RitualProgressRing: View {
    /// 环的外径。
    static let diameter: CGFloat = 52
    /// 环的线宽。
    static let lineWidth: CGFloat = 6
    /// 出现时从零画到当前进度的时长，秒。
    static let drawDuration = 0.7

    let progress: Double
    @ViewState private var drawn = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isComplete: Bool { progress >= 1 }

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: Self.lineWidth)
            Circle().trim(from: 0, to: reduceMotion ? progress : drawn)
                .stroke(.tint, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if isComplete {
                Image(systemName: "checkmark").font(.system(size: 17, weight: .bold)).foregroundStyle(.tint)
            }
        }
        .padding(Self.lineWidth / 2)
        .frame(width: Self.diameter, height: Self.diameter)
        .animation(reduceMotion ? nil : .easeOut(duration: Self.drawDuration), value: drawn)
        .onAppear { drawn = progress }
        .onChange(of: progress) { _, value in drawn = value }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("每日目标", "Daily goal"))
        .accessibilityValue(isComplete ? L10n.text("已达成", "Reached") : "\(Int((progress * 100).rounded(.down)))%")
        .accessibilityIdentifier("ritual.progress")
    }
}

// MARK: - 分类构成

/// 色条按投入分段，下方逐行写出分类名与时长；颜色不单独传达信息。只有一个分类时不画色条。
private struct RitualComposition: View {
    /// 色条高度。
    static let barHeight: CGFloat = 6
    /// 相邻色段的间隙。
    static let segmentGap: CGFloat = 2
    /// 色段的最小宽度，极小份额仍然可见。
    static let minimumSegment: CGFloat = 4

    /// 合并行的色点与分类色点同尺寸。
    static let dotDiameter = CategoryDot(token: nil).diameter

    let rows: [RitualShareRow]

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            if rows.count > 1 { bar }
            VStack(spacing: FocusDesign.Space.tight) {
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: FocusDesign.PanelSpace.row) {
                        label(row).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                        Text(TimeMath.formatDuration(row.seconds)).monospacedDigit()
                            .foregroundStyle(.secondary).fixedSize()
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .accessibilityIdentifier("ritual.categories")
    }

    private var bar: some View {
        GeometryReader { proxy in
            let widths = Self.segmentWidths(rows.map(\.seconds), in: proxy.size.width)
            HStack(spacing: Self.segmentGap) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Rectangle().fill(color(row)).frame(width: widths[index])
                }
            }
        }
        .frame(height: Self.barHeight)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func label(_ row: RitualShareRow) -> some View {
        if row.isRemainder {
            HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.tight) {
                Circle().fill(color(row)).frame(width: Self.dotDiameter, height: Self.dotDiameter)
                    .accessibilityHidden(true)
                Text(row.name)
            }
        } else {
            CategoryLabel(row.name, token: row.colorToken)
        }
    }

    /// 合并行用更浅的系统灰，与“未分类”的系统灰分开。
    private func color(_ row: RitualShareRow) -> AnyShapeStyle {
        row.isRemainder ? AnyShapeStyle(.tertiary) : AnyShapeStyle(CategoryColor.color(for: row.colorToken))
    }

    /// 按份额分配宽度。不足最小宽度的色段补到最小宽度，多出的部分从最宽的色段扣除。
    static func segmentWidths(_ seconds: [TimeInterval], in width: CGFloat) -> [CGFloat] {
        let free = width - segmentGap * CGFloat(max(0, seconds.count - 1))
        let total = seconds.reduce(0, +)
        guard total > 0, free > 0 else { return seconds.map { _ in 0 } }
        var widths = seconds.map { max(minimumSegment, free * CGFloat($0 / total)) }
        let overflow = widths.reduce(0, +) - free
        if overflow > 0, let widest = widths.indices.max(by: { widths[$0] < widths[$1] }) {
            widths[widest] = max(minimumSegment, widths[widest] - overflow)
        }
        return widths
    }
}
