/**
 * [INPUT]: 依赖系统窗口配色、控制器错误与调用方草稿表单。
 * [OUTPUT]: 提供统一标题、底部动作和纵向字段 EditorField。
 * [POS]: 编辑弹层共用的外壳；字段、校验和提交仍由调用方拥有。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct EditorSheet<Content: View, Actions: View>: View {
    let title: String
    let controller: SessionController
    var width: CGFloat = 460
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            if controller.errorMessage != nil {
                ControllerErrorNotice(controller: controller)
            }
            HStack(spacing: 12) { actions }
                .padding(.top, 8)
        }
        .textFieldStyle(.roundedBorder)
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .padding(24)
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
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
