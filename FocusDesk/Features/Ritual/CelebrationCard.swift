/**
 * [INPUT]: 依赖 L10n 的中英文文案、Celebration 事实、CelebrationAnimation 时序、CelebrationEmblem 圆章与 FocusDesign。
 * [OUTPUT]: 提供固定尺寸的达成小卡与读屏事实；验收可注入动画时刻。
 * [POS]: 左章右文的紧凑构图。圆章到左、上、下三边的可见留白相等，卡宽贴合最长文案。
 *        只有圆章取动画帧，文字与玻璃保持安静。
 *        首次与里程碑只多一行事实。静态预览与减少动态效果不创建时钟。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CelebrationCard: View {
    private typealias Style = FocusDesign.CelebrationStyle
    static let width = Style.width
    static let height = Style.height
    static let symbolSide = Style.symbolSide

    let celebration: Celebration
    var reduceMotionOverride: Bool? = nil
    var elapsedOverride: TimeInterval? = nil
    /// 宿主给动画与音效同一个呈现起点，内容加载不会错开完成时刻。
    var animationStart: Date? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var startedAt = Date()
    @ViewState private var finished = false

    private var reducesMotion: Bool { reduceMotionOverride ?? reduceMotion }

    static func accessibilityText(for celebration: Celebration) -> String {
        [celebration.title, celebration.detail].compactMap { $0 }.joined(separator: L10n.text("，", ", "))
    }

    var body: some View {
        HStack(spacing: FocusDesign.Space.control) {
            Group {
                if reducesMotion {
                    CelebrationEmblem(frame: .complete)
                } else if let elapsedOverride {
                    CelebrationEmblem(frame: CelebrationAnimation.frame(at: elapsedOverride))
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 60, paused: finished)) { context in
                        CelebrationEmblem(frame: finished ? .complete : CelebrationAnimation.frame(
                            at: context.date.timeIntervalSince(startedAt)))
                    }
                }
            }
            .frame(width: Self.symbolSide, height: Self.symbolSide)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                Text(celebration.title).font(Style.titleFont)
                if let detail = celebration.detail {
                    Text(detail).font(Style.detailFont).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1)
        .padding(FocusDesign.PanelSpace.edge)
        .frame(width: Self.width, height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(for: celebration))
        .accessibilityIdentifier("celebration.card")
        .task(id: reducesMotion) {
            guard !reducesMotion, elapsedOverride == nil else { return }
            startedAt = animationStart ?? Date()
            finished = false
            let remaining = max(0, CelebrationAnimation.animationDuration - Date().timeIntervalSince(startedAt))
            do { try await Task.sleep(for: .seconds(remaining)) }
            catch { return }
            finished = true
        }
    }
}
