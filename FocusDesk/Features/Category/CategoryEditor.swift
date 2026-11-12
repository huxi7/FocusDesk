/**
 * [INPUT]: 依赖 SessionController 的 saveCategory 与错误呈现、CategoryPalette 的令牌序列、
 *          CategoryColor 与 CategoryDot 的颜色映射、EditorSheet 与 EditorTextField。ViewState 复用系统 State。
 * [OUTPUT]: 提供分类草稿 CategoryDraft、新建与编辑共用的弹层 CategoryRecordEditor，以及色点的中文名称。
 * [POS]: Category 的唯一编辑入口，由 CategoryView 以弹层呈现。草稿自己提交；保存失败保留草稿，弹层不关闭。
 *        选中态用外圈描边表达，不依赖色相。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

// MARK: - 草稿

struct CategoryDraft: Identifiable {
    /// 弹层身份。每次打开都建立新草稿。
    let id = UUID()
    /// nil 表示新建。
    let categoryID: UUID?
    var name: String
    /// nil 只出现在尚未配色的分类上；保存时控制器保留原值。
    var colorToken: String?

    /// 新建草稿预选下一个未使用的颜色，与自动分配的结果一致。
    init(newIn snapshot: WorkspaceSnapshot) {
        categoryID = nil
        name = ""
        colorToken = CategoryPalette.nextToken(existing: snapshot.categories.map(\.colorToken))
    }

    init(editing category: CategoryRecord) {
        categoryID = category.id
        name = category.name
        colorToken = category.colorToken
    }

    var isNew: Bool { categoryID == nil }
    var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// 失败时控制器保存错误信息，草稿不变。
    @MainActor
    func save(with controller: SessionController) -> Bool {
        controller.perform { try controller.saveCategory(id: categoryID, name: name, colorToken: colorToken) }
    }
}

// MARK: - 弹层

struct CategoryRecordEditor: View {
    @Bindable var controller: SessionController
    @Environment(\.dismiss) private var dismiss
    @ViewState private var draft: CategoryDraft

    private static let swatchDiameter: CGFloat = 16
    private static let ringWidth: CGFloat = 2

    init(controller: SessionController, draft: CategoryDraft) {
        self.controller = controller
        _draft = State(initialValue: draft)
    }

    var body: some View {
        EditorSheet(title: draft.isNew ? "新建分类" : "编辑分类", controller: controller) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                EditorTextField(title: "名称", prompt: "输入分类名称", text: $draft.name,
                                identifier: "category.name")
                HStack(spacing: FocusDesign.Space.row) {
                    Text("颜色").font(FocusDesign.fieldLabel)
                    Spacer(minLength: FocusDesign.Space.row)
                    HStack(spacing: FocusDesign.Space.tight) {
                        ForEach(CategoryPalette.tokens, id: \.self) { swatch($0) }
                    }
                }
            }
        } actions: {
            Spacer()
            Button("取消", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(draft.isNew ? "添加" : "保存") {
                if draft.save(with: controller) { dismiss() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!draft.canSave || controller.isRecovering)
            .accessibilityIdentifier("category.save")
        }
    }

    private func swatch(_ token: String) -> some View {
        let isSelected = draft.colorToken == token
        let name = CategoryColor.name(for: token)
        return Button { draft.colorToken = token } label: {
            CategoryDot(token: token, diameter: Self.swatchDiameter)
                .padding(FocusDesign.Space.tight)
                .overlay {
                    if isSelected {
                        Circle().strokeBorder(Color.primary, lineWidth: Self.ringWidth)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("category.color.\(token)")
    }
}

// MARK: - 颜色名称

extension CategoryColor {
    /// 色点的中文名称。未分配与未知令牌回落为灰色，与 color(for:) 的回落一致。
    static func name(for token: String?) -> String {
        switch token {
        case "blue": "蓝色"
        case "purple": "紫色"
        case "pink": "粉色"
        case "red": "红色"
        case "orange": "橙色"
        case "yellow": "黄色"
        case "green": "绿色"
        case "teal": "青绿色"
        case "indigo": "靛蓝色"
        case "brown": "棕色"
        default: "灰色"
        }
    }
}
