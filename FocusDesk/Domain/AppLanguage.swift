/**
 * [INPUT]: 系统语言列表、工作区已提交的语言偏好与 Observation。
 * [OUTPUT]: AppLanguage 提供语言匹配和区域设置。L10n 按当前语言取文案。
 * [POS]: 界面和后台错误共用语言。应用根发布选择，预览只读自己的快照。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation
import Synchronization

enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case chinese = "zh-Hans"
    case english = "en"

    var name: String { self == .chinese ? "简体中文" : "English" }
    var locale: Locale { Locale(identifier: self == .chinese ? "zh_CN" : "en_US") }

    static func preferred(in languages: [String]) -> Self {
        for tag in languages {
            switch tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first {
            case "zh": return .chinese
            case "en": return .english
            default: continue
            }
        }
        return languages.isEmpty ? .chinese : .english
    }

    static let system = preferred(in: Locale.preferredLanguages)
    static var current: Self { L10n.context.language }

    func text(_ chinese: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
        self == .chinese ? chinese() : english()
    }
}

enum L10n {
    @TaskLocal static var context = LanguageContext()

    static func days(_ count: Int) -> String {
        text("\(count) 天", count == 1 ? "1 day" : "\(count) days")
    }

    static func text(_ chinese: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
        AppLanguage.current.text(chinese(), english())
    }
}

/// 主线程发布变化，后台备份与快照校验可同步读取。
@Observable final class LanguageContext: Sendable {
    private let stored = Mutex<AppLanguage>(.chinese)

    var language: AppLanguage {
        access(keyPath: \.language)
        return stored.withLock { $0 }
    }

    @MainActor func bind(to workspace: WorkspaceState) {
        apply(workspace.snapshot.reminderPreferences.language)
        workspace.onLanguageChange = { [weak self] in self?.apply($0) }
    }

    @MainActor func apply(_ preference: AppLanguage?) {
        let next = preference ?? .system
        guard stored.withLock({ $0 }) != next else { return }
        withMutation(keyPath: \.language) { stored.withLock { $0 = next } }
    }
}
