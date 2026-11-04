/**
 * [INPUT]: 依赖 FocusDesign、控制器错误与调用方草稿表单。
 * [OUTPUT]: 提供单一滚动区、固定标题与动作行；按内容高度决定是否滚动。
 * [POS]: 内容左右同为 24 点；滚动条位于外边缘，错误提示与动作固定。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct EditorSheet<Content: View, Actions: View>: View {
    let title: String
    let controller: SessionController
    var width: CGFloat = FocusDesign.editorWidth
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions
    @ViewState private var contentHeight: CGFloat?
    @ViewState private var errorHeight: CGFloat = 0

    private var maximumContentHeight: CGFloat {
        let errorSpace = controller.errorMessage == nil ? 0 : errorHeight + FocusDesign.Space.group
        return max(0, FocusDesign.editorContentHeight - errorSpace)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
            Text(title)
                .font(FocusDesign.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, FocusDesign.Space.page)
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { contentHeight = $0 }
            }
            .contentMargins(.horizontal, FocusDesign.Space.page, for: .scrollContent)
            .contentMargins(.trailing, FocusDesign.Space.tight, for: .scrollIndicators)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(contentHeight ?? maximumContentHeight, maximumContentHeight))
            if controller.errorMessage != nil {
                ControllerErrorNotice(controller: controller)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { errorHeight = $0 }
                    .padding(.horizontal, FocusDesign.Space.page)
            }
            HStack(spacing: FocusDesign.Space.control) { actions }
                .padding(.horizontal, FocusDesign.Space.page)
        }
        .textFieldStyle(.roundedBorder)
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .groupBoxStyle(FocusGroupBoxStyle())
        .padding(.vertical, FocusDesign.Space.page)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
