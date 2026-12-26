/**
 * [INPUT]: 依赖 L10n、系统语义颜色、字体、GroupBox、SwiftUI 布局与 NSSegmentedControl。
 * [OUTPUT]: 提供共享边距、字体与达成小卡令牌。EditorRow 对齐自定义标签与原生控件。
 *           ToolbarSegments 为概览、分类、设置与界面预览提供静态底色的原生分段。
 * [POS]: 工作台与设置共用卡片；浮窗四边外边距共用 16 点常量。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

enum FocusDesign {
    enum Space {
        static let tight: CGFloat = 4
        static let control: CGFloat = 8
        static let row: CGFloat = 12
        static let group: CGFloat = 16
        static let card: CGFloat = 12
        static let section: CGFloat = 24
        static let page: CGFloat = 24
    }

    // MARK: - 菜单栏浮窗
    enum PanelSpace {
        static let row: CGFloat = 12
        static let group: CGFloat = 16
        static let edge: CGFloat = 16
        static let cornerRadius: CGFloat = 20
    }

    // MARK: - 达成庆祝
    enum CelebrationStyle {
        static let width: CGFloat = 224
        static let height: CGFloat = 96
        /// 圆章的画布。四周各留 8 点给波纹。
        static let symbolSide: CGFloat = 64
        /// 圆章外径。圆章到卡片左、上、下三边的可见留白同为 24 点。
        static let sealDiameter: CGFloat = 48
        /// 画环阶段的线宽。满环后向内加粗，直到成为实心圆章。
        static let ringLineWidth: CGFloat = 4
        static let checkSide: CGFloat = 28
        static let checkLineWidth: CGFloat = 3.5
        static let accent = Color.accentColor
        /// 圆章下方的同色软影：不透明度、模糊半径与下移量。
        static let sealShadowOpacity = 0.25
        static let sealShadowRadius: CGFloat = 4
        static let sealShadowOffset: CGFloat = 2
        /// 实心圆章上的对勾，与系统强调色按钮上的文字同色。
        static let onAccent = Color.white
        static let titleFont = FocusDesign.title
        static let detailFont = Font.callout
    }

    static let cornerRadius: CGFloat = 12
    static let editorWidth: CGFloat = 420
    static let recordEditorWidth: CGFloat = 500
    static let editorContentHeight: CGFloat = 400
    static let noteInputHeight: CGFloat = 64
    static let noteEditorHeight: CGFloat = 140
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
            .padding(FocusDesign.Space.card)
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

/// 短值字段采用左右排列；自由文本使用 EditorTextField。
struct EditorRow<Title: View, Content: View>: View {
    let label: Title
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) where Title == Text {
        self.init(label: { Text(title) }, content: content)
    }

    init(@ViewBuilder label: () -> Title, @ViewBuilder content: () -> Content) {
        self.label = label()
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.section) {
            label.font(FocusDesign.fieldLabel)
                .fixedSize()
            content
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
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
            Button(L10n.text("选择日期", "Choose date"), systemImage: "calendar") { showingCalendar.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help(L10n.text("选择\(title)", "Choose \(title)")).accessibilityIdentifier("\(identifier).showCalendar")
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

// MARK: - 自由文本输入

struct EditorTextField: View {
    let title: String
    let prompt: String
    @Binding var text: String
    let identifier: String
    var initiallyFocused = true
    @FocusState private var focused: Bool

    var body: some View {
        EditorRow(title) {
            TextField(title, text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { focused = true })
                .accessibilityIdentifier(identifier)
        }
        .onAppear { if initiallyFocused { focused = true } }
    }
}

// MARK: - 标题与箭头共享同一展开动作

struct RowDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: FocusDesign.Space.control) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption).frame(width: 12).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    configuration.label
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? L10n.text("已展开", "Expanded") : L10n.text("已折叠", "Collapsed"))
            if configuration.isExpanded { configuration.content }
        }
    }
}

struct ToolbarSegments<Selection: CaseIterable & Equatable>: ToolbarContent {
    let id: String
    let label: String
    @Binding var selection: Selection
    let title: KeyPath<Selection, String>
    var disabled = false

    var body: some ToolbarContent {
        ToolbarItem(id: id, placement: .principal) {
            ToolbarSegmentPicker(selection: $selection, title: title)
                .disabled(disabled)
                .background(.background.secondary, in: Capsule())
                .overlay { Capsule().strokeBorder(.separator, lineWidth: 0.5) }
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

/// 挂入窗口后再填充分段，首帧就采用工具栏的尺寸与选中位置。
private struct ToolbarSegmentPicker<Selection: CaseIterable & Equatable>: NSViewRepresentable {
    @Binding var selection: Selection
    let title: KeyPath<Selection, String>

    func makeNSView(context: Context) -> Control { Control() }

    func updateNSView(_ control: Control, context: Context) {
        control.isEnabled = context.environment.isEnabled
        control.picker = self
    }

    final class Control: NSSegmentedControl {
        private let options = Array(Selection.allCases)
        var picker: ToolbarSegmentPicker? {
            didSet { synchronize() }
        }

        // 工具栏在接入窗口前就会请求尺寸。测量与显示分离，避免提前触发选中动画。
        private var initialSize: NSSize?
        override var intrinsicContentSize: NSSize {
            guard window == nil, let picker else { return super.intrinsicContentSize }
            if let initialSize { return initialSize }
            let sizing = NSSegmentedControl(labels: options.map { $0[keyPath: picker.title] },
                                            trackingMode: .selectOne, target: nil, action: nil)
            sizing.controlSize = .extraLarge
            sizing.segmentDistribution = .fillEqually
            let size = sizing.intrinsicContentSize
            initialSize = size
            return size
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            initialSize = nil
            controlSize = .extraLarge
            segmentDistribution = .fillEqually
            target = self
            action = #selector(selectOption)
            synchronize()
            invalidateIntrinsicContentSize()
        }

        private func synchronize() {
            guard window != nil, let picker else { return }
            if segmentCount != options.count { segmentCount = options.count }
            for (index, option) in options.enumerated() {
                let title = option[keyPath: picker.title]
                if label(forSegment: index) != title { setLabel(title, forSegment: index) }
            }
            if let index = options.firstIndex(of: picker.selection), selectedSegment != index {
                selectedSegment = index
            }
        }

        @objc private func selectOption() {
            guard options.indices.contains(selectedSegment) else { return }
            picker?.selection = options[selectedSegment]
        }
    }
}
