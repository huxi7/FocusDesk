/**
 * [INPUT]: 依赖 CategoryPalette 令牌、系统语义颜色与快照。
 * [OUTPUT]: 提供令牌到系统语义色的映射、按分类 ID 取令牌，以及分类色点组件。
 * [POS]: 分类颜色的唯一渲染入口。记录页、概览、浮窗、分类页与编辑弹层都调用它。
 *        颜色只加速识别，不单独传达信息；分类名始终与色点同屏。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum CategoryColor {
    /// 未分配与未知令牌都回落为系统灰。完整校验已拒绝未知令牌，这里只兜底。
    static func color(for token: String?) -> Color {
        switch token {
        case "blue": .blue
        case "purple": .purple
        case "pink": .pink
        case "red": .red
        case "orange": .orange
        case "yellow": .yellow
        case "green": .green
        case "teal": .teal
        case "indigo": .indigo
        case "brown": .brown
        default: .secondary
        }
    }

    /// 记录未分类时返回 nil，由调用方回落为灰色。
    static func token(for categoryID: UUID?, in snapshot: WorkspaceSnapshot) -> String? {
        guard let categoryID else { return nil }
        return snapshot.categories.first { $0.id == categoryID }?.colorToken
    }
}

/// 分类色点。与分类名同屏出现，不单独承担语义。
struct CategoryDot: View {
    let token: String?
    var diameter: CGFloat = 8

    var body: some View {
        Circle()
            .fill(CategoryColor.color(for: token))
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}
