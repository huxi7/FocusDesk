/**
 * [INPUT]: 依赖 L10n、SwiftUI 列宽光标、拖动手势与紧凑详情绑定。
 * [OUTPUT]: 宽窗为事项详情保留主空间，左侧时间轴默认 280 点；窄窗优先时间轴并允许返回。
 * [POS]: 细线对齐时间轴右缘，拖动热区留在详情侧；详情至少保留 340 点。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewRecordsSplit<Records: View, Detail: View>: View {
    @Binding var showingDetail: Bool
    @ViewBuilder var records: Records
    @ViewBuilder var detail: Detail
    @ViewState private var preferredWidth: CGFloat = 280
    @GestureState private var dragOffset: CGFloat = 0

    private let minimumTimelineWidth: CGFloat = 240
    private let maximumTimelineWidth: CGFloat = 420
    private let minimumDetailWidth: CGFloat = 340
    private let dividerWidth: CGFloat = 9
    private let splitThreshold: CGFloat = 680

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width >= splitThreshold {
                let maximumWidth = min(maximumTimelineWidth, geometry.size.width - minimumDetailWidth - dividerWidth)
                let restingWidth = min(preferredWidth, maximumWidth)
                let width = min(maximumWidth, max(minimumTimelineWidth, restingWidth + dragOffset))
                HStack(spacing: 0) {
                    records.frame(width: width).frame(maxHeight: .infinity).clipped()
                    divider(restingWidth: restingWidth, maximumWidth: maximumWidth)
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                }
                .clipped()
                .coordinateSpace(name: "history.recordsSplit")
            } else if showingDetail {
                VStack(spacing: 0) {
                    HStack {
                        Button(L10n.text("返回时间轴", "Back to timeline"), systemImage: "chevron.left") { showingDetail = false }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("history.backToTimeline")
                        Spacer()
                    }.padding(.horizontal, FocusDesign.Space.page).padding(.vertical, FocusDesign.Space.row)
                    Divider()
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                records.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityIdentifier("history.contentSplit")
    }

    private func divider(restingWidth: CGFloat, maximumWidth: CGFloat) -> some View {
        Color.clear
            .frame(width: dividerWidth)
            .overlay(alignment: .leading) { Divider().frame(width: 1).allowsHitTesting(false) }
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("history.recordsSplit"))
                .updating($dragOffset) { value, offset, _ in offset = value.translation.width }
                .onEnded { value in
                    preferredWidth = min(maximumWidth, max(minimumTimelineWidth, restingWidth + value.translation.width))
                })
            .accessibilityElement()
            .accessibilityLabel(L10n.text("时间轴宽度", "Timeline width"))
            .accessibilityValue(L10n.text("\(Int(restingWidth)) 点", "\(Int(restingWidth)) points"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: preferredWidth = min(maximumWidth, restingWidth + 20)
                case .decrement: preferredWidth = max(minimumTimelineWidth, restingWidth - 20)
                @unknown default: break
                }
            }
            .help(L10n.text("拖动调整时间轴宽度", "Drag to resize the timeline"))
            .accessibilityIdentifier("history.contentDivider")
    }
}
