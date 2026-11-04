/**
 * [INPUT]: 依赖 Bundle 的应用标识；不读取业务数据。
 * [OUTPUT]: 提供正式版、开发版与本地版本对比包的名称、目录名、窗口标题与开发工具权限。
 * [POS]: 应用身份的唯一运行时映射；界面与存储共用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum AppIdentity: String, Sendable {
    case production = "local.focusdesk.app"
    case development = "local.focusdesk.app.dev"
    case comparisonLatest = "local.focusdesk.app.cmp.latest"
    case comparisonCommit = "local.focusdesk.app.cmp.commit"

    static let current = AppIdentity(bundleIdentifier: Bundle.main.bundleIdentifier)

    init(bundleIdentifier: String?) {
        // 只有正式标识使用原库；命令行和未识别构建均隔离。
        self = AppIdentity(rawValue: bundleIdentifier ?? "") ?? .development
    }

    var supportsInterfacePreview: Bool { self != .production }

    var displayName: String {
        switch self {
        case .production: "FocusDesk"
        case .development: "FocusDesk Dev"
        case .comparisonLatest: "FocusDesk Dev·最新"
        case .comparisonCommit: "FocusDesk Dev·提交版"
        }
    }

    var dataDirectoryName: String {
        switch self {
        case .production: "FocusDesk"
        case .development: "FocusDesk-Dev"
        case .comparisonLatest: "FocusDesk-Cmp-Latest"
        case .comparisonCommit: "FocusDesk-Cmp-Commit"
        }
    }

    func windowTitle(_ title: String) -> String {
        self == .production ? title : "\(title) · Dev"
    }
}
