/**
 * [INPUT]: 依赖 SwiftUI.State 的公开属性包装器。
 * [OUTPUT]: 提供同一类型的 ViewState 别名。
 * [POS]: 避开 SDK 27 同名宏；CLT 未附带 SwiftUIMacros。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

// MARK: - 编译器名称消歧

// 使用系统 State 实现；不另写状态存储或通知机制。
// SDK 27 的 @State 会优先解析到同名宏。
// 本地 CLT 缺少该宏插件，别名使声明继续使用属性包装器。
typealias ViewState<Value> = SwiftUI.State<Value>
