/**
 * [INPUT]: 依赖 Bundle 的应用标识；不读取业务数据。
 * [OUTPUT]: 提供开发版与日常版的名称、目录名和窗口标题。
 * [POS]: 应用身份的唯一运行时映射；界面与存储共用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum AppIdentity: String, Sendable {
    case production = "local.focusdesk.app"
    case development = "local.focusdesk.app.dev"

    static let current = AppIdentity(bundleIdentifier: Bundle.main.bundleIdentifier)

    init(bundleIdentifier: String?) {
        // 只有正式标识使用原库；命令行和未识别构建均隔离。
        self = bundleIdentifier == Self.production.rawValue ? .production : .development
    }

    var displayName: String {
        self == .production ? "FocusDesk" : "FocusDesk Dev"
    }

    var dataDirectoryName: String {
        self == .production ? "FocusDesk" : "FocusDesk-Dev"
    }

    func windowTitle(_ title: String) -> String {
        self == .production ? title : "\(title) · Dev"
    }
}
