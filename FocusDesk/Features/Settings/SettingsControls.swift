/**
 * [INPUT]: L10n、依赖共享 EditorRow、FocusDesign 间距与 SwiftUI 原生开关、数值控件。
 * [OUTPUT]: 提供设置滚动页、可组合标签的字段行、原生开关、数字输入和参数停用修饰。
 * [POS]: 设置四个分区共用的控件层。保存失败显示在所属行下方；参数停用时保留控件并降低不透明度。
 *        数值在回车或失焦后提交，并回读实际值。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

// MARK: - 分区滚动页

/// 页面边距、区块间距与最大宽度同计划页。每个分区各用一个实例，滚动位置互不影响。
struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) { content }
                .frame(maxWidth: FocusDesign.pageWidth)
                .padding(FocusDesign.Space.page)
                .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - 字段行

/// 左标签、右控件。failure 非空时在本行下方标红，其他行不受影响。
struct SettingsRow<Title: View, Content: View>: View {
    let label: Title
    let failure: String?
    let content: Content

    init(_ title: String, failure: String? = nil, @ViewBuilder content: () -> Content) where Title == Text {
        self.init(failure: failure, label: { Text(title) }, content: content)
    }

    init(failure: String? = nil, @ViewBuilder label: () -> Title, @ViewBuilder content: () -> Content) {
        self.label = label()
        self.failure = failure
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
            EditorRow(label: { label }) {
                content.fixedSize()
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings.rowError")
            }
        }
    }
}

struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool
    let identifier: String

    var body: some View {
        Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
            .accessibilityIdentifier(identifier)
    }
}

// MARK: - 数值

struct SettingsNumber: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var unit = L10n.text("分钟", "min")
    let identifier: String
    var showsStepper = true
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
            if showsStepper {
                Stepper(title, value: $value, in: range).labelsHidden()
                    .accessibilityIdentifier(identifier)
            }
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

// MARK: - 参数停用

extension View {
    /// 所属开关关闭时，参数保留原位与原值，只禁用并变淡。布局不移动。
    func settingsParameter(active: Bool) -> some View {
        disabled(!active).opacity(active ? 1 : 0.4)
    }
}
