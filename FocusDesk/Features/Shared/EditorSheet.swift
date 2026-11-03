/**
 * [INPUT]: 依赖 FocusDesign、控制器错误与调用方草稿表单。
 * [OUTPUT]: 提供单一滚动区、固定标题与动作行、纵向字段 EditorField。
 * [POS]: 测量内容和错误提示分配高度；滚动条与卡片动作分开。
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
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { contentHeight = $0 }
            }
            .contentMargins(.trailing, FocusDesign.scrollGutter, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(contentHeight ?? maximumContentHeight, maximumContentHeight))
            if controller.errorMessage != nil {
                ControllerErrorNotice(controller: controller)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { errorHeight = $0 }
            }
            HStack(spacing: FocusDesign.Space.control) { actions }
        }
        .textFieldStyle(.roundedBorder)
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .groupBoxStyle(FocusGroupBoxStyle())
        .padding(FocusDesign.Space.page)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// 字段标题在输入上方，长标签不会挤占输入宽度。
struct EditorField<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            Text(title).font(FocusDesign.fieldLabel)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
