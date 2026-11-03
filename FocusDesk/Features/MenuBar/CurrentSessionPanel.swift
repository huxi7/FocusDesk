/**
 * [INPUT]: 依赖计时状态、校准显示时钟与结束成功回调。
 * [OUTPUT]: 提供暂停或继续、独立文字结束按钮。
 * [POS]: 结束成功后交回浮窗展示反馈；不参与工作台导航。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CurrentSessionPanel: View {
    @Bindable var controller: SessionController
    var onEnd: (SessionRecord) -> Void

    var body: some View {
        SessionTimeView(controller: controller) { now in
            if let session = controller.currentSession {
                VStack(alignment: .leading, spacing: 12) {
                    Text(session.title)
                        .font(.system(size: 16, weight: .semibold)).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    HStack {
                        Text(FocusPresentation.categoryName(session.categoryID, in: controller.snapshot))
                        Spacer()
                        Text(FocusPresentation.status(session.status))
                    }.font(.caption).foregroundStyle(.secondary)
                    Text(TimeMath.clockDuration(TimeMath.duration(of: session, at: now)))
                        .font(.system(size: 40, weight: .regular, design: .rounded).monospacedDigit())
                        .contentTransition(.identity).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityLabel("本次累计专注")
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
                                Label("暂停", systemImage: "pause.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .accessibilityIdentifier("session.pause")
                        } else {
                            Button {
                                _ = controller.perform { try controller.resume() }
                            } label: {
                                Label("继续", systemImage: "play.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("session.resume")
                        }
                        Button("结束专注", systemImage: "stop.fill") {
                            if controller.perform({ try controller.end() }) { onEnd(session) }
                        }
                        .buttonStyle(.glass).fixedSize()
                        .help("结束专注").accessibilityIdentifier("session.end")
                    }
                    .controlSize(.large)
                    .buttonBorderShape(.capsule)
                }
            }
        }
    }
}
