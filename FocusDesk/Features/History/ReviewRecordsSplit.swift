/**
 * [INPUT]: 依赖 SwiftUI 列宽光标、拖动手势与两列视图。
 * [OUTPUT]: 提供静态细线和限于内容区域的可调宽记录列表与详情。
 * [POS]: 替代嵌套 HSplitView；外层系统侧栏独占窗口分栏。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReviewRecordsSplit<Records: View, Detail: View>: View {
    @ViewBuilder var records: Records
    @ViewBuilder var detail: Detail
    @ViewState private var preferredWidth: CGFloat = 260
    @GestureState private var dragOffset: CGFloat = 0

    private let minimumListWidth: CGFloat = 200
    private let maximumListWidth: CGFloat = 420
    private let minimumDetailWidth: CGFloat = 300
    private let dividerWidth: CGFloat = 9

    var body: some View {
        GeometryReader { geometry in
            let maximumWidth = max(minimumListWidth,
                                   min(maximumListWidth, geometry.size.width - minimumDetailWidth - dividerWidth))
            let restingWidth = min(preferredWidth, maximumWidth)
            let width = min(maximumWidth, max(minimumListWidth, restingWidth + dragOffset))
            HStack(spacing: 0) {
                records.frame(width: width)
                    .frame(maxHeight: .infinity)
                    .clipped()
                divider(restingWidth: restingWidth, maximumWidth: maximumWidth)
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            .clipped()
            .coordinateSpace(name: "history.recordsSplit")
        }
        .accessibilityIdentifier("history.contentSplit")
    }

    private func divider(restingWidth: CGFloat, maximumWidth: CGFloat) -> some View {
        Color.clear
            .frame(width: dividerWidth)
            .overlay { Divider().allowsHitTesting(false) }
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("history.recordsSplit"))
                .updating($dragOffset) { value, offset, _ in offset = value.translation.width }
                .onEnded { value in
                    preferredWidth = min(maximumWidth, max(minimumListWidth, restingWidth + value.translation.width))
                })
            .accessibilityElement()
            .accessibilityLabel("记录列表宽度")
            .accessibilityValue("\(Int(restingWidth)) 点")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: preferredWidth = min(maximumWidth, restingWidth + 20)
                case .decrement: preferredWidth = max(minimumListWidth, restingWidth - 20)
                @unknown default: break
                }
            }
            .help("拖动调整记录列表宽度")
            .accessibilityIdentifier("history.contentDivider")
    }
}
