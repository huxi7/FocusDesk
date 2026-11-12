/**
 * [INPUT]: 依赖提醒值类型与 Observation；不依赖窗口或存储。
 * [OUTPUT]: 提供菜单栏呈现值、浮窗模式、焦点请求及工作区草稿重置。
 * [POS]: 系统菜单栏读取呈现值；主动提醒更新不改变已有输入焦点。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@Observable @MainActor
final class StatusPanelState {
    enum Mode: Equatable { case hidden, ordinary, reminder }
    private(set) var mode = Mode.hidden
    var menuBarPresentation: MenuBarPresentation?
    private(set) var prompt: ReminderPrompt?
    private(set) var focusRequest = 0
    private(set) var isEditingNextFirstTask = false
    var nextFirstTaskTitle = ""
    @ObservationIgnored private var prefilledID: UUID?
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
        if isNew {
            mode = .reminder
            isEditingNextFirstTask = false
        }
        return isNew
    }

    func dismissReminder(_ id: UUID) {
        guard prompt?.id == id else { return }
        prompt = nil
        if mode == .reminder { mode = .hidden }
        isEditingNextFirstTask = false
    }

    func hide() {
        mode = .hidden
        prompt = nil
    }

    func editNextFirstTask() {
        isEditingNextFirstTask = true
        focusRequest += 1
    }

    func beginNextFirstTask(_ value: ReminderPrompt) {
        prompt = value
        mode = .reminder
        editNextFirstTask()
    }

    func markStartTitleEdited() { hasEditedStartTitle = true }
    func resetStartTitleEditing() { hasEditedStartTitle = false }

    /// 成功替换工作区后清除旧草稿。窗口模式与提醒身份仍由外壳决定。
    func resetWorkspaceDrafts() {
        nextFirstTaskTitle = ""
        isEditingNextFirstTask = false
        prefilledID = nil
        hasEditedStartTitle = false
    }

    /// 一个 ID 只尝试预填一次。空白字符也属于用户草稿。
    func prefillingStartTitle(_ draft: String) -> String {
        guard let prompt, prefilledID != prompt.id else { return draft }
        for action in prompt.actions {
            if case .start(let title) = action {
                prefilledID = prompt.id
                return draft.isEmpty && !hasEditedStartTitle ? title : draft
            }
        }
        return draft
    }
}
