/**
 * [INPUT]: 依赖 L10n、CategoryColor 的令牌映射、CategoryDot、FocusDesign 间距与 AppKit 图像绘制。
 * [OUTPUT]: 提供色点加分类名的行内标签、系统菜单选项标签，以及各带色点的分类范围文字。
 * [POS]: CategoryColor 的组合层；色点与分类名在此成对出现。
 *        布局内使用 CategoryDot。系统菜单与可换行文字只接受图像，改用同一映射绘成的色点图像。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

// MARK: - 布局内的色点与分类名

/// 色点紧贴以分类名开头的文字；多行时色点对齐首行。
struct CategoryLabel: View {
    let text: String
    let token: String?

    init(_ text: String, token: String?) {
        self.text = text
        self.token = token
    }

    /// 未分类与失效 ID 显示“未分类”和系统灰。
    init(categoryID: UUID?, in snapshot: WorkspaceSnapshot) {
        self.init(FocusPresentation.categoryName(categoryID, in: snapshot),
                  token: CategoryColor.token(for: categoryID, in: snapshot))
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FocusDesign.Space.tight) {
            CategoryDot(token: token)
            Text(text)
        }
    }
}

// MARK: - 系统菜单选项

/// 系统菜单只绘制文字与图像，色点以图像呈现。
struct CategoryMenuLabel: View {
    let text: String
    let token: String?
    @Environment(\.self) private var environment

    init(_ text: String, token: String?) {
        self.text = text
        self.token = token
    }

    var body: some View {
        Label { Text(text) } icon: { CategoryColor.dotImage(for: token, in: environment) }
    }
}

// MARK: - 可换行的分类范围

/// 分类名以顿号连接，各带色点。单个 Text 保留自然换行与截断。
/// 前后缀与分类名同属一段文字；辅助功能只朗读文字。
struct CategoryScopeText: View {
    let categories: [CategoryRecord]
    var leading = ""
    var trailing = ""
    @Environment(\.self) private var environment

    var body: some View {
        let list = categories.enumerated().reduce(Text(verbatim: leading)) { list, item in
            let dot = CategoryColor.dotImage(for: item.element.colorToken, in: environment)
            return Text("\(list)\(Text(verbatim: item.offset > 0 ? L10n.text("、", ", ") : ""))\(dot) \(Text(verbatim: item.element.name))")
        }
        Text("\(list)\(Text(verbatim: trailing))")
            .accessibilityLabel(leading + categories.map(\.name).joined(separator: L10n.text("、", ", ")) + trailing)
    }
}

extension CategoryColor {
    /// 色点图像按所在环境的外观取色，保留原色，不随文字前景色着色。
    /// 直径沿用 CategoryDot 的默认值，两种色点保持同一尺寸。
    static func dotImage(for token: String?, in environment: EnvironmentValues) -> Image {
        let resolved = color(for: token).resolve(in: environment)
        let fill = NSColor(srgbRed: CGFloat(resolved.red), green: CGFloat(resolved.green),
                           blue: CGFloat(resolved.blue), alpha: CGFloat(resolved.opacity))
        let diameter = CategoryDot(token: token).diameter
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            fill.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return Image(nsImage: image)
    }
}
