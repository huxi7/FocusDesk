/**
 * [INPUT]: 依赖系统语义颜色、字体、原生 GroupBox 与 SwiftUI 布局。
 * [OUTPUT]: 提供视觉常量、灰底分组、字段、开关与月历输入。
 * [POS]: 工作台与编辑弹层共用视觉规则；业务视图只组合内容，不定义另一套皮肤。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum FocusDesign {
    enum Space {
        static let tight: CGFloat = 4
        static let control: CGFloat = 8
        static let row: CGFloat = 12
        static let group: CGFloat = 16
        static let section: CGFloat = 24
        static let page: CGFloat = 24
    }

    static let cornerRadius: CGFloat = 12
    static let fieldLabelWidth: CGFloat = 76
    static let scrollGutter: CGFloat = 20
    static let editorWidth: CGFloat = 500
    static let recordEditorWidth: CGFloat = 600
    static let editorContentHeight: CGFloat = 360
    static let pageWidth: CGFloat = 760
    static let title = Font.title3.weight(.semibold)
    static let sectionTitle = Font.headline
    static let fieldLabel = Font.body
    static let detail = Font.callout
}

struct FocusSurface<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(FocusDesign.Space.group)
            .background(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.045),
                        in: RoundedRectangle(cornerRadius: FocusDesign.cornerRadius))
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: FocusDesign.cornerRadius)
                        .strokeBorder(.separator, lineWidth: 1)
                }
            }
    }
}

struct FocusGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            configuration.label.font(FocusDesign.sectionTitle)
            FocusSurface { configuration.content }
        }
    }
}

/// 短字段使用统一标签列；长文本使用 EditorField 的上方标签。
struct EditorRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.row) {
            Text(title).font(FocusDesign.fieldLabel)
                .frame(width: FocusDesign.fieldLabelWidth, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct EditorToggle: View {
    let title: String
    @Binding var isOn: Bool
    let identifier: String

    var body: some View {
        HStack(spacing: FocusDesign.Space.row) {
            Text(title).font(FocusDesign.fieldLabel)
            Spacer(minLength: FocusDesign.Space.row)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
                .accessibilityIdentifier(identifier)
        }
    }
}

/// 日期可直接输入，也可通过明确的月历按钮选日；两者共用同一草稿。
struct EditorDatePicker: View {
    let title: String
    @Binding var date: Date
    let identifier: String
    @ViewState private var showingCalendar = false

    var body: some View {
        HStack(spacing: FocusDesign.Space.control) {
            DatePicker(title, selection: $date, displayedComponents: .date)
                .labelsHidden().datePickerStyle(.field).fixedSize()
                .accessibilityIdentifier(identifier)
            Button("选择日期", systemImage: "calendar") { showingCalendar.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help("选择\(title)").accessibilityIdentifier("\(identifier).showCalendar")
                .popover(isPresented: $showingCalendar) {
                    DatePicker(title, selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden()
                        .padding(FocusDesign.Space.row).fixedSize()
                        .onChange(of: date) { _, _ in showingCalendar = false }
                        .onExitCommand { showingCalendar = false }
                }
        }
    }
}
