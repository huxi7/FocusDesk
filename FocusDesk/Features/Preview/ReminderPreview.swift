/**
 * [INPUT]: 依赖 ReminderSample 的固定提醒、MenuReminderHeader 的提醒主体、预览工作区的计时控制器与环境注入的试播动作。
 * [OUTPUT]: 提供主动提醒预览区 ReminderPreview。
 * [POS]: Preview 的提醒验收区。内嵌提醒主体逐秒计数；试播经真实提醒宿主，在状态项下方以非激活方式出现。
 *        试播的开始表单绑定示例工作区：试播前把示例计时调整到提醒对应的状态，计时动作不进入业务工作区。
 *        试播不经提醒引擎，不占每日额度，不发系统通知。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReminderPreview: View {
    let workspace: PreviewWorkspace
    @Environment(\.previewFeedback) private var actions
    @ViewState private var sample = ReminderSample.startSuggested
    /// 计数的参照时刻。换样本时重取，内嵌计数从样本设定的时长走起。
    @ViewState private var anchor = Date()

    /// 与日常浮窗同宽。
    private static let panelWidth: CGFloat = 360

    var body: some View {
        GroupBox("主动提醒") {
            VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                Text("到电脑前迟迟未开始、暂停过久或临近收工时出现。菜单栏与系统通知之后才弹出浮窗，不抢焦点。")
                    .font(FocusDesign.detail).foregroundStyle(.secondary)
                HStack(spacing: FocusDesign.Space.row) {
                    Picker("提醒状态", selection: $sample) {
                        ForEach(ReminderSample.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                    .accessibilityIdentifier("preview.reminderSample")
                    Button("试播", action: present)
                        .accessibilityLabel("试播\(sample.rawValue)")
                        .accessibilityIdentifier("preview.reminder")
                        .disabled(actions == nil)
                }
                MenuReminderHeader(prompt: sample.prompt(now: anchor, sessionTitle: ReminderSample.sessionTitle),
                                   action: { _ in })
                    .buttonStyle(.borderless)
                    .padding(FocusDesign.PanelSpace.edge)
                    .frame(maxWidth: Self.panelWidth, alignment: .leading)
                    .overlay {
                        RoundedRectangle(cornerRadius: FocusDesign.PanelSpace.cornerRadius).strokeBorder(.separator)
                    }
                    .id(sample)
            }
        }
        .groupBoxStyle(FocusGroupBoxStyle())
        .buttonStyle(.bordered)
        .accessibilityIdentifier("preview.reminders")
        .onChange(of: sample) { _, _ in anchor = Date() }
    }

    /// 先把示例计时调整到提醒对应的状态，再交给真实宿主。调整失败时错误由示例控制器呈现。
    private func present() {
        let controller = workspace.controller
        guard Self.prepare(controller, for: sample.kind) else { return }
        let title = controller.currentSession?.title ?? ReminderSample.sessionTitle
        actions?.reminder(sample.prompt(now: Date(), sessionTitle: title), controller, workspace.navigation)
    }

    /// 暂停提醒需要一条暂停中的示例记录；开工与收工提醒需要空闲状态与空的事项名。
    @discardableResult
    static func prepare(_ controller: SessionController, for kind: ReminderKind) -> Bool {
        controller.perform {
            switch kind {
            case .pause:
                if controller.currentSession == nil {
                    try controller.start(title: ReminderSample.sessionTitle, categoryID: nil)
                }
                if controller.currentSession?.status == .running { try controller.pause() }
            case .start, .wrapUp:
                if controller.currentSession != nil { try controller.end() }
                controller.draftTitle = ""
            }
        }
    }
}
