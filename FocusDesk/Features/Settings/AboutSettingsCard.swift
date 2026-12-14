/**
 * [INPUT]: 应用包版本、AppIdentity 的产品名与反馈邮箱、Clipboard 和 L10n。
 * [OUTPUT]: AboutSettingsCard 展示版本和意见反馈，支持复制邮箱与手动选择。
 * [POS]: 数据分区和界面预览共用。复制结果只保留在当前卡片。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

struct AboutSettingsCard: View {
    var version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    var pasteboard: NSPasteboard = .general
    @ViewState private var copied: Bool?
    @ViewState private var copyAttempt = 0

    static var title: String {
        let name = AppIdentity.production.displayName
        return L10n.text("关于 \(name)", "About \(name)")
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                if let version {
                    SettingsRow(L10n.text("版本", "Version")) {
                        Text(version).foregroundStyle(.secondary).textSelection(.enabled)
                            .accessibilityIdentifier("settings.about")
                    }
                    Divider()
                }
                feedbackRow
            }
        } label: { Text(Self.title) }
    }

    private var feedbackRow: some View {
        SettingsRow(L10n.text("意见反馈", "Feedback"),
                    failure: copied == false ? L10n.text("复制失败，请选中邮箱手动复制。", "Select the address and copy it manually.") : nil) {
            HStack(spacing: FocusDesign.Space.row) {
                Text(verbatim: AppIdentity.feedbackEmail)
                    .foregroundStyle(.secondary).textSelection(.enabled)
                Button(copied == true ? L10n.text("已复制", "Copied") : L10n.text("复制邮箱", "Copy email"),
                       systemImage: copied == true ? "checkmark" : "doc.on.doc") {
                    copied = Clipboard.copy(AppIdentity.feedbackEmail, to: pasteboard)
                    copyAttempt += 1
                }
                .help(L10n.text("复制邮箱，发邮件告诉我们你的建议或遇到的问题。",
                                "Copy the address to email us a suggestion or report a problem."))
                .accessibilityIdentifier("settings.copyFeedbackEmail")
                .task(id: copyAttempt) {
                    guard copied == true else { return }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    copied = nil
                }
            }
        }
    }
}
