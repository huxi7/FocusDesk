/**
 * [INPUT]: 依赖共享 EditorRow 和 SwiftUI 原生数值控件。
 * [OUTPUT]: 提供单行设置字段和可输入数值的步进控件。
 * [POS]: 设置沿用旧版字段高度与对齐；数值确认后提交。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct SettingsRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        EditorRow(title) {
            content.fixedSize()
        }
    }
}

struct SettingsNumber: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var unit = "分钟"
    let identifier: String
    @ViewState private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: FocusDesign.Space.control) {
            TextField(title, text: $draft)
                .multilineTextAlignment(.trailing).monospacedDigit()
                .textFieldStyle(.roundedBorder).frame(width: 48)
                .focused($focused).onSubmit(commit)
                .accessibilityLabel(title).accessibilityIdentifier(identifier + ".value")
            Text(unit).foregroundStyle(.secondary)
            Stepper(title, value: $value, in: range).labelsHidden()
                .accessibilityIdentifier(identifier)
        }.fixedSize()
        .onAppear { draft = String(value) }
        .onChange(of: value) { _, next in draft = String(next) }
        .onChange(of: focused) { _, editing in if !editing { commit() } }
    }

    private func commit() {
        if let entered = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)) {
            let next = min(range.upperBound, max(range.lowerBound, entered))
            if next != value { value = next }
        }
        draft = String(value)
    }
}
