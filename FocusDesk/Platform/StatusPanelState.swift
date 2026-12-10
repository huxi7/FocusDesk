/**
 * [INPUT]: 依赖提醒值类型与 Observation；不依赖窗口或存储。
 * [OUTPUT]: 提供菜单栏呈现值、达成脉冲帧、浮窗模式、焦点请求及工作区草稿重置。
 * [POS]: 系统菜单栏读取呈现值与脉冲帧；主动提醒更新保留用户输入，可替换仍由系统预填的建议。
 *        脉冲帧由外壳推进，与呈现值分开存放，逐秒刷新不打断脉冲。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@Observable @MainActor
final class StatusPanelState {
    enum Mode: Equatable { case hidden, ordinary, reminder }
    private(set) var mode = Mode.hidden
    var menuBarPresentation: MenuBarPresentation?
    /// 达成脉冲的当前帧；常态为 nil。标签只据此替换目标环图像。
    var goalPulseFrame: Int?
    private(set) var prompt: ReminderPrompt?
    private(set) var focusRequest = 0
    @ObservationIgnored private var prefilledID: UUID?
    @ObservationIgnored private var automaticTitle: String?
    @ObservationIgnored private var hasEditedStartTitle = false

    var visiblePrompt: ReminderPrompt? { mode == .reminder ? prompt : nil }
    var dismissesOnOutsideClick: Bool { mode == .ordinary }

    func open() {
        mode = .ordinary
        focusRequest += 1
    }

    /// 返回 true 才需要显示窗口；同一 ID 只更新内容。
    @discardableResult
    func present(_ value: ReminderPrompt) -> Bool {
        let isNew = prompt?.id != value.id
        prompt = value
        if isNew { mode = .reminder }
        return isNew
    }

    func dismissReminder(_ id: UUID) {
        guard prompt?.id == id else { return }
        prompt = nil
        if mode == .reminder { mode = .hidden }
    }

    func hide() {
        mode = .hidden
        prompt = nil
    }

    func markStartTitleEdited() { hasEditedStartTitle = true }
    func resetStartTitleEditing() { hasEditedStartTitle = false }

    /// 成功替换工作区后清除旧草稿。窗口模式与提醒身份仍由外壳决定。
    func resetWorkspaceDrafts() {
        prefilledID = nil
        automaticTitle = nil
        hasEditedStartTitle = false
    }

    /// 同一提醒的建议被移除时，只更新仍由系统预填的草稿。
    func prefillingStartTitle(_ draft: String) -> String {
        guard let prompt, !hasEditedStartTitle else { return draft }
        let suggestion = prompt.actions.compactMap { action -> String? in
            if case .start(let title) = action { return title }
            return nil
        }.first
        if prefilledID == prompt.id {
            guard let automaticTitle, draft == automaticTitle else { return draft }
        } else {
            automaticTitle = nil
            guard draft.isEmpty, suggestion != nil else { return draft }
        }
        prefilledID = prompt.id
        automaticTitle = suggestion ?? ""
        return suggestion ?? ""
    }
}
