/**
 * [INPUT]: SettingsForm 的语言偏好与可选的系统登录项。
 * [OUTPUT]: AppPreferencesCard 在通用卡片中提供界面语言与登录时打开。
 * [POS]: 显示分区接入系统登录项。隔离预览只展示语言选择。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct AppPreferencesCard: View {
    let form: SettingsForm
    var loginItem: LoginItemSetting?

    private var language: AppLanguage { form.language.wrappedValue }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                let label = language.text("界面语言", "Language")
                SettingsRow(label, failure: form.failure(.language)) {
                    Picker(label, selection: form.language) {
                        ForEach(AppLanguage.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden()
                    .accessibilityIdentifier("settings.language")
                }
                if let loginItem {
                    Divider()
                    loginRow(loginItem)
                }
            }
        } label: { Text(language.text("通用", "General")) }
    }

    private func loginRow(_ loginItem: LoginItemSetting) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            SettingsRow(L10n.text("登录时打开", "Open at login"), failure: form.failure(.loginItem)) {
                SettingsSwitch(title: L10n.text("登录时打开", "Open at login"), isOn: Binding(get: { loginItem.isOn }, set: { enabled in
                    form.commit(.loginItem) { try loginItem.setEnabled(enabled) }
                }), identifier: "settings.loginItem")
            }
            switch loginItem.status {
            case .requiresApproval:
                HStack(spacing: FocusDesign.Space.row) {
                    Text(L10n.text("系统设置中尚未允许", "Approval required in System Settings")).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button(L10n.text("打开登录项设置", "Open Login Items")) { loginItem.openSystemSettings() }
                        .buttonStyle(.borderless).font(.callout)
                        .accessibilityIdentifier("settings.loginItemApproval")
                }
            case .notFound:
                Text(L10n.text("系统未找到本应用的登录项", "macOS couldn’t find this login item.")).font(.caption).foregroundStyle(.secondary)
            case .enabled, .disabled:
                EmptyView()
            }
        }
    }
}
