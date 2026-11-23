/**
 * [INPUT]: 依赖 RitualSummary 值与 Observation；不依赖窗口、控制器或存储。
 * [OUTPUT]: 提供仪式事实、呈现身份与试播期间的暂停副本。
 * [POS]: RitualPanelHost 的状态半边，与 StatusPanelState 之于提醒浮窗同构。
 *        仪式没有输入，状态只有事实。真实仪式同日只更新事实，换日重建呈现身份；每次试播也重建。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@Observable @MainActor
final class RitualPanelState {
    private(set) var summary: RitualSummary?
    private(set) var presentationID = UUID()

    var day: CalendarDay? { summary?.day }

    /// 试播结束时放回被暂停的真实事实。
    func restore(_ value: RitualSummary?) {
        summary = value
        presentationID = UUID()
    }

    /// 返回 true 表示换了统计日。
    @discardableResult
    func present(_ value: RitualSummary) -> Bool {
        let isNewDay = summary?.day != value.day
        if isNewDay { presentationID = UUID() }
        if summary != value { summary = value }
        return isNewDay
    }

    func clear() { summary = nil }
}
