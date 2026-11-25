/**
 * [INPUT]: 依赖 FeedbackSamples 的事实、RitualPanel 与 CelebrationCard 的内容，以及环境注入的试播动作。
 * [OUTPUT]: 提供达成庆祝、日结束仪式预览和试播环境。提醒试播使用独立浮窗。
 * [POS]: Preview 的正向反馈验收区。三种庆祝同时试播小卡与脉冲，四种仪式在真实位置呈现。
 *        内嵌小卡只显示完成态；动画与声音由试播触发。
 *        真实宿主自行隔离试播，不登记账本；关闭与收束只收起面板。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

/// 应用装配根注入真实宿主。未注入时按钮停用，离屏预览不依赖应用服务。
struct PreviewFeedbackActions: Sendable {
    var celebrate: @MainActor @Sendable (Celebration) -> Void
    var ritual: @MainActor @Sendable (RitualSummary) -> Void
    /// 提醒浮窗的计时动作只交给示例控制器。
    var reminder: @MainActor @Sendable (ReminderPrompt, SessionController, WorkbenchNavigation) -> Void
    var stopReminder: @MainActor @Sendable () -> Void
}

private struct PreviewFeedbackKey: EnvironmentKey {
    static let defaultValue: PreviewFeedbackActions? = nil
}

extension EnvironmentValues {
    var previewFeedback: PreviewFeedbackActions? {
        get { self[PreviewFeedbackKey.self] }
        set { self[PreviewFeedbackKey.self] = newValue }
    }
}

struct FeedbackPreview: View {
    let workspace: PreviewWorkspace
    @Environment(\.previewFeedback) private var actions
    @ViewState private var sample = RitualSample.floor

    private var day: CalendarDay {
        DayBoundary(workspace.controller.snapshot).day(containing: workspace.referenceDate)
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: FocusDesign.Space.section) {
            GroupBox("达成庆祝") {
                VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                    Text("当天专注跨过每日目标时出现，每个统计日至多一次。")
                        .font(FocusDesign.detail).foregroundStyle(.secondary)
                    ForEach(CelebrationSample.allCases) { sample in
                        let event = sample.celebration(on: day)
                        HStack(spacing: FocusDesign.Space.row) {
                            CelebrationCard(celebration: event, reduceMotionOverride: true)
                            Button("试播") { actions?.celebrate(event) }
                                .accessibilityLabel("试播\(sample.rawValue)")
                                .accessibilityIdentifier("preview.celebrate.\(sample)")
                                .disabled(actions == nil)
                        }
                    }
                }
            }
            .accessibilityIdentifier("preview.celebrations")
            GroupBox("日结束仪式") {
                VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                    Text("当天有专注时，仪式在收工钟点自动出现。计时进行中或暂停时，等记录结束再出现。昨天未收束可在今天补做。")
                        .font(FocusDesign.detail).foregroundStyle(.secondary)
                    let summary = sample.summary(on: day)
                    HStack(spacing: FocusDesign.Space.row) {
                        Picker("仪式状态", selection: $sample) {
                            ForEach(RitualSample.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.menu).labelsHidden().fixedSize()
                        .accessibilityIdentifier("preview.ritualSample")
                        Button("试播") { actions?.ritual(summary) }
                            .accessibilityLabel("试播\(sample.rawValue)")
                            .accessibilityIdentifier("preview.ritual")
                            .disabled(actions == nil)
                    }
                    RitualPanel(summary: summary, complete: {}).id(sample)
                }
            }
            .accessibilityIdentifier("preview.rituals")
        }
        .groupBoxStyle(FocusGroupBoxStyle())
        .buttonStyle(.bordered)
        .accessibilityIdentifier("preview.feedback")
    }
}
