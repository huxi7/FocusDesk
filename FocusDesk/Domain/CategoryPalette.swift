/**
 * [INPUT]: 依赖 Foundation。
 * [OUTPUT]: 提供分类颜色的固定令牌序列、自动分配、迁移分配与合法性判断。
 * [POS]: Domain 的颜色契约。界面把令牌映射为系统语义色；Domain 不引用 SwiftUI。
 *        未分配与未知令牌都由界面回落为系统灰。
 *        令牌顺序错开相近色相：前五个令牌两两不相近，粉、靛蓝、棕排在其相近色之后。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

/// 分类颜色的固定令牌。顺序即自动分配顺序，也是编辑弹层的色点顺序。
/// 正式库迁移到 V5 后不得重排或删除：重排会让同一批旧数据补出不同的颜色。
enum CategoryPalette {
    static let tokens: [String] = [
        "blue", "purple", "orange", "green", "red", "teal", "yellow", "pink", "indigo", "brown"
    ]

    /// 在 8 点色点上难以分辨的令牌对。自动分配的前五个令牌不得同时包含其中一对。
    static let similarPairs: [(String, String)] = [
        ("pink", "red"), ("blue", "indigo"), ("purple", "indigo"),
        ("orange", "yellow"), ("orange", "brown"), ("green", "teal")
    ]

    /// 缺失颜色的呈现令牌。界面映射为系统灰，不参与分配。
    static let fallback = "gray"

    /// nil 表示尚未分配。未知令牌视为无效，由完整快照校验拒绝。
    static func isValid(_ token: String?) -> Bool {
        guard let token else { return true }
        return tokens.contains(token)
    }

    /// 取第一个未被使用的令牌。全部占用时按已用数量回绕。
    static func nextToken(existing: [String?]) -> String {
        let used = Set(existing.compactMap { $0 })
        if let free = tokens.first(where: { !used.contains($0) }) { return free }
        return tokens[used.count % tokens.count]
    }

    /// 旧版备份缺少颜色时，按创建顺序补齐。已有令牌的位置不动。
    /// SQLite 迁移走同一规则：按 created_at 升序逐项调用 nextToken。
    static func assignMissing(_ categories: inout [CategoryRecord]) {
        var assigned = categories.compactMap(\.colorToken)
        let missing = categories.indices
            .filter { categories[$0].colorToken == nil }
            .sorted { categories[$0].createdAt < categories[$1].createdAt }
        for index in missing {
            let token = nextToken(existing: assigned)
            categories[index].colorToken = token
            assigned.append(token)
        }
    }
}
