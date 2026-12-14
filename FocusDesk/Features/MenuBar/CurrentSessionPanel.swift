/**
 * [INPUT]: 依赖 L10n 的中英文文案、浮窗间距、计时状态、显示时钟、动作成功回调与 CategoryLabel 的分类色点。
 * [OUTPUT]: 提供原计时按钮与 MenuSessionActions；成功提交后才回报提醒动作。当前事项的分类名前带色点。
 * [POS]: 暂停与继续共用 Command-Shift-P；动作回报不要求集成方再次提交。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CurrentSessionPanel: View {
    @Bindable var controller: SessionController
    var onEnd: (SessionRecord) -> Void
    var onReminderAction: (ReminderAction) -> Void = { _ in }

    var body: some View {
        SessionTimeView(controller: controller) { now in
            if let session = controller.currentSession {
                VStack(alignment: .leading, spacing: FocusDesign.PanelSpace.row) {
                    Text(session.title)
                        .font(.system(size: 16, weight: .semibold)).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    HStack {
                        CategoryLabel(categoryID: session.categoryID, in: controller.snapshot)
                        Spacer()
                        Text(FocusPresentation.status(session.status))
                    }.font(.caption).foregroundStyle(.secondary)
                    Text(TimeMath.clockDuration(TimeMath.duration(of: session, at: now)))
                        .font(.system(size: 40, weight: .regular, design: .rounded).monospacedDigit())
                        .contentTransition(.identity).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityLabel(L10n.text("本次累计专注", "Session focus time"))
                        .accessibilityValue(TimeMath.formatDuration(TimeMath.duration(of: session, at: now)))
                        .accessibilityIdentifier("session.duration")
                    if session.status == .paused && !session.note.isEmpty {
                        Text(session.note).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                    HStack(spacing: 20) {
                        if session.status == .running {
                            Button {
                                _ = controller.perform { try controller.pause() }
                            } label: {
                                Label(L10n.text("暂停", "Pause"), systemImage: "pause.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .keyboardShortcut("p", modifiers: [.command, .shift])
                            .help(L10n.text("暂停专注（Command-Shift-P）", "Pause session (Command-Shift-P)"))
                            .accessibilityIdentifier("session.pause")
                        } else {
                            Button {
                                MenuSessionActions.resume(controller, onSuccess: onReminderAction)
                            } label: {
                                Label(L10n.text("继续", "Resume"), systemImage: "play.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .keyboardShortcut("p", modifiers: [.command, .shift])
                            .help(L10n.text("继续专注（Command-Shift-P）", "Resume session (Command-Shift-P)"))
                            .accessibilityIdentifier("session.resume")
                        }
                        Button(L10n.text("结束专注", "End session"), systemImage: "stop.fill") {
                            MenuSessionActions.end(controller, onEnd: onEnd, onSuccess: onReminderAction)
                        }
                        .buttonStyle(.glass).fixedSize()
                        .help(L10n.text("结束专注", "End session")).accessibilityIdentifier("session.end")
                    }
                    .controlSize(.large)
                    .buttonBorderShape(.capsule)
                }
            }
        }
    }
}

/// 原按钮与测试共用保存边界；失败只更新控制器错误，不发送动作。
@MainActor
enum MenuSessionActions {
    @discardableResult
    static func start(_ controller: SessionController, onSuccess: (ReminderAction) -> Void) -> Bool {
        guard controller.perform({ try controller.start(title: controller.draftTitle, categoryID: controller.draftCategoryID) }),
              let session = controller.currentSession else { return false }
        onSuccess(.start(title: session.title))
        return true
    }

    static func resume(_ controller: SessionController, onSuccess: (ReminderAction) -> Void) {
        if controller.perform({ try controller.resume() }) { onSuccess(.resume) }
    }

    static func end(_ controller: SessionController, onEnd: (SessionRecord) -> Void,
                    onSuccess: (ReminderAction) -> Void) {
        guard let session = controller.currentSession else { return }
        if controller.perform({ try controller.end() }) {
            onEnd(session)
            onSuccess(.end)
        }
    }
}
