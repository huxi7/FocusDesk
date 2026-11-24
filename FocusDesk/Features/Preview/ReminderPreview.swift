/**
 * [INPUT]: 依赖 ReminderSample、默认等待时长、计时提醒主体、独立收工小卡与试播环境。
 * [OUTPUT]: 按场景试播主动浮窗。开工、暂停、收工各展示一张卡。
 * [POS]: 工作台内的提醒验收区。开工卡切换事项预填状态，试播使用相同样本。
 *        试播触发真实呈现宿主；计时动作只提交到隔离示例工作区。
 *        试播不经提醒引擎。离开预览撤回试播。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct ReminderPreview: View {
    let workspace: PreviewWorkspace
    @Environment(\.previewFeedback) private var actions
    @ViewState private var scenario = ReminderKind.start
    @ViewState private var opening = ReminderSample.startSuggested
    @ViewState private var anchor = Date()

    /// 样本与真实浮窗同宽。紧凑布局允许样本自然缩窄。
    private static let panelWidth: CGFloat = 360

    private var selectedSample: ReminderSample {
        switch scenario {
        case .start: opening
        case .pause: .pause
        case .wrapUp: .wrapUp
        }
    }

    var body: some View {
        GroupBox("主动提醒") {
            VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                playbackControls
                Divider()
                rules
                Divider()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: FocusDesign.Space.group, alignment: .topLeading)],
                          alignment: .leading, spacing: FocusDesign.Space.section) {
                    ForEach([opening, .pause, .wrapUp], id: \.kind) { sample in
                        sampleCard(sample)
                    }
                }
            }
        }
        .groupBoxStyle(FocusGroupBoxStyle())
        .buttonStyle(.bordered)
        .accessibilityIdentifier("preview.reminders")
        .onAppear { anchor = .now }
        .onChange(of: opening) { _, _ in
            scenario = .start
            anchor = .now
        }
        .onDisappear { actions?.stopReminder() }
    }

    private var playbackControls: some View {
        HStack(spacing: FocusDesign.Space.control) {
            Picker("试播场景", selection: $scenario) {
                Text("开工").tag(ReminderKind.start)
                Text("暂停").tag(ReminderKind.pause)
                Text("收工").tag(ReminderKind.wrapUp)
            }
            .pickerStyle(.segmented).fixedSize()
            .accessibilityIdentifier("preview.reminderScenario")
            Button("试播浮窗", action: play)
                .accessibilityIdentifier("preview.reminder.panel")
                .disabled(actions == nil)
        }
    }

    private var rules: some View {
        let snooze = ReminderAction.snoozePresenceMinutes
        return VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            Text("默认怎么提醒").font(.headline)
            Text("开工和暂停到设定时间直接弹窗。点 × 收起，在电脑前再累计 \(snooze) 分钟后重弹。")
            Text("开工点「今天不再提醒」可停到明天。收工点 × 就结束当天的收工提醒。")
            Text("日结束仪式在收工后总结当天专注，触发条件见「反馈」。")
        }
        .font(FocusDesign.detail)
    }

    private func sampleCard(_ sample: ReminderSample) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            Text(sample.kind == .start ? "开工提醒" : sample.rawValue).font(.headline)
            Text(sample.explanation).font(FocusDesign.detail).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if sample.kind == .start {
                Picker("事项名称", selection: $opening) {
                    Text("上次事项").tag(ReminderSample.startSuggested)
                    Text("留空").tag(ReminderSample.startBlank)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .accessibilityIdentifier("preview.reminderOpening")
            }
            let prompt = sample.prompt(now: anchor, sessionTitle: ReminderSample.sessionTitle)
            Group {
                if sample.kind == .wrapUp {
                    WrapUpReminderCard(prompt: prompt, close: {})
                } else {
                    MenuReminderHeader(prompt: prompt, action: { _ in })
                        .buttonStyle(.borderless)
                        .padding(FocusDesign.PanelSpace.edge)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .overlay { RoundedRectangle(cornerRadius: FocusDesign.PanelSpace.cornerRadius).strokeBorder(.separator) }
        }
        .frame(maxWidth: Self.panelWidth, alignment: .leading)
    }

    private func play() {
        guard let actions else { return }
        let controller = workspace.controller
        let sample = selectedSample
        guard Self.prepare(controller, for: sample.kind) else { return }
        let title = controller.currentSession?.title ?? ReminderSample.sessionTitle
        actions.reminder(sample.prompt(now: .now, sessionTitle: title), controller, workspace.navigation)
    }

    /// 开工和暂停试播复用示例计时。收工卡只显示事实，无需改计时状态。
    @discardableResult
    static func prepare(_ controller: SessionController, for kind: ReminderKind) -> Bool {
        controller.perform {
            switch kind {
            case .pause:
                if controller.currentSession == nil {
                    try controller.start(title: ReminderSample.sessionTitle, categoryID: nil)
                }
                if controller.currentSession?.status == .running { try controller.pause() }
            case .start:
                if controller.currentSession != nil { try controller.end() }
                controller.draftTitle = ""
            case .wrapUp:
                break
            }
        }
    }
}
