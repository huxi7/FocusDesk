/**
 * [INPUT]: L10n、依赖备注草稿、FocusSurface 与系统文本容器行内距。
 * [OUTPUT]: 提供无自绘焦点圈、整块可聚焦、支持换行与长文滚动的备注输入区。
 * [POS]: 补记与独立备注弹层共用编辑行为；保存仍由调用方提交。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

struct NoteInput: View {
    @Binding var text: String
    let identifier: String
    var height: CGFloat = FocusDesign.noteInputHeight
    var initiallyFocused = false
    @FocusState private var focused: Bool

    var body: some View {
        FocusSurface {
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .frame(height: height)
                .focused($focused)
                .padding(.horizontal, -NSTextContainer().lineFragmentPadding)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(L10n.text("记录进展或下一步…", "Record progress or next steps…"))
                            .font(.body).foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(L10n.text("备注", "Note"))
                .accessibilityIdentifier(identifier)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { focused = true })
        .onAppear { if initiallyFocused { focused = true } }
    }
}
