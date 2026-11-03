/**
 * [INPUT]: 依赖 TimelineView 与 SessionController 校准后的 now。
 * [OUTPUT]: 提供按状态节流的 SessionTimeView 显示时钟。
 * [POS]: 仅触发界面刷新；不写数据库，不绕过时钟跳变保护。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct SessionTimeView<Content: View>: View {
    @Bindable var controller: SessionController
    var refreshIdleDate = false
    @ViewBuilder var content: (Date) -> Content

    var body: some View {
        if controller.currentSession?.status == .running && !controller.isRecovering {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let _ = context.date
                content(controller.now)
            }
        } else if refreshIdleDate {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let _ = context.date
                content(controller.now)
            }
        } else {
            content(controller.now)
        }
    }
}
