/**
 * [INPUT]: 依赖 Bundle 的应用标识与 Info.plist 预览开关；不读取业务数据。
 * [OUTPUT]: 提供日常应用与未打包隔离环境的名称、目录名、反馈邮箱、统一日志子系统及界面预览开关。
 * [POS]: 应用身份与预览能力的唯一运行时映射；界面与存储共用。
 *        未打包与未知 Bundle ID 固定回落隔离目录，防止测试或裸进程写入真实学习库。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

enum AppIdentity: String, Sendable {
    case production = "local.focusdesk.app"
    case development = "local.focusdesk.app.dev"

    static let feedbackEmail = "0x7link@gmail.com"

    /// 全应用统一的 OSLog 日志子系统标识。
    static let subsystem = AppIdentity.production.rawValue
    /// Info.plist 界面预览开关键；缺失时仅在隔离身份默认开启。
    static let showsPreviewInfoKey = "FocusDeskShowsPreview"

    static let current = AppIdentity(bundleIdentifier: Bundle.main.bundleIdentifier)

    /// 当前进程是否启用界面预览：优先读取 Info.plist 开关，对外发布构建设为 false 即可完整剥离。
    static var currentShowsInterfacePreview: Bool {
        let override = Bundle.main.object(forInfoDictionaryKey: showsPreviewInfoKey) as? Bool
        return current.supportsInterfacePreview(infoPlistFlag: override)
    }

    init(bundleIdentifier: String?) {
        // 只有正式标识使用真实库；命令行、测试运行器与未识别构建均隔离。
        self = AppIdentity(rawValue: bundleIdentifier ?? "") ?? .development
    }

    func supportsInterfacePreview(infoPlistFlag: Bool? = nil) -> Bool {
        infoPlistFlag ?? (self != .production)
    }

    var displayName: String {
        switch self {
        case .production: "FocusDesk"
        case .development: "FocusDesk Dev"
        }
    }

    var dataDirectoryName: String {
        switch self {
        case .production: "FocusDesk"
        case .development: "FocusDesk-Dev"
        }
    }
}
