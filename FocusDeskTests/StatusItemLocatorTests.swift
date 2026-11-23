/**
 * [INPUT]: 依赖 StatusItemLocator 的纯坐标换算与给定屏幕尺寸。
 * [OUTPUT]: 验证主副屏、负坐标、分数点、空矩形、非法数值与溢出边界。
 * [POS]: 平台几何契约。测试不读取真实 AX 树，也不申请权限或移动光标。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("状态项定位坐标")
struct StatusItemLocatorTests {
    @Test("主屏顶部的状态项按自身高度翻转 Y 坐标")
    func primaryScreen() {
        let actual = convert(CGRect(x: 1_200, y: 0, width: 120, height: 24))
        #expect(actual == CGRect(x: 1_200, y: 876, width: 120, height: 24))
    }

    @Test("左侧副屏保留负 X 坐标")
    func screenToLeft() {
        let actual = convert(CGRect(x: -1_000, y: 180, width: 80, height: 24))
        #expect(actual == CGRect(x: -1_000, y: 696, width: 80, height: 24))
    }

    @Test("上方副屏的负 AX Y 换成高于主屏的 AppKit Y")
    func screenAbove() {
        let actual = convert(CGRect(x: 300, y: -800, width: 100, height: 24))
        #expect(actual == CGRect(x: 300, y: 1_676, width: 100, height: 24))
    }

    @Test("下方副屏换成负 AppKit Y")
    func screenBelow() {
        let actual = convert(CGRect(x: 600, y: 900, width: 100, height: 24))
        #expect(actual == CGRect(x: 600, y: -24, width: 100, height: 24))
    }

    @Test("右侧异尺寸副屏仍使用主屏高度")
    func screenToRight() {
        let actual = convert(CGRect(x: 1_700, y: -180, width: 100, height: 24))
        #expect(actual == CGRect(x: 1_700, y: 1_056, width: 100, height: 24))
    }

    @Test("保留分数点，不按 Retina 像素放大或取整")
    func fractionalPoints() {
        let actual = convert(CGRect(x: 1_204.5, y: 5.5, width: 83.5, height: 22))
        #expect(actual == CGRect(x: 1_204.5, y: 872.5, width: 83.5, height: 22))
    }

    @Test("主屏高度改变时重新换算，不使用旧屏幕尺寸")
    func changedPrimaryScreen() {
        let frame = CGRect(x: 600, y: 0, width: 100, height: 33)
        #expect(StatusItemLocator.appKitFrame(fromAccessibilityFrame: frame, primaryScreenHeight: 1_117)
                == CGRect(x: 600, y: 1_084, width: 100, height: 33))
    }

    @Test("拒绝空尺寸、负尺寸、非有限值与溢出的矩形")
    func invalidFrames() {
        let invalid: [CGRect] = [
            .zero, .null, .infinite,
            CGRect(x: 1, y: 2, width: 0, height: 24),
            CGRect(x: 1, y: 2, width: 100, height: 0),
            CGRect(x: 1, y: 2, width: -100, height: 24),
            CGRect(x: 1, y: 2, width: 100, height: -24),
            CGRect(x: CGFloat.nan, y: 2, width: 100, height: 24),
            CGRect(x: 1, y: CGFloat.nan, width: 100, height: 24),
            CGRect(x: 1, y: 2, width: CGFloat.infinity, height: 24),
            CGRect(x: 1, y: 2, width: 100, height: CGFloat.nan),
            CGRect(x: CGFloat.greatestFiniteMagnitude, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 24),
            CGRect(x: 0, y: CGFloat.greatestFiniteMagnitude, width: 100, height: CGFloat.greatestFiniteMagnitude)
        ]
        for frame in invalid { #expect(convert(frame) == nil, "拒绝无效矩形：\(frame)") }
    }

    @Test("无有效主屏时不给出推测坐标")
    func invalidPrimaryScreen() {
        let frame = CGRect(x: 600, y: 0, width: 100, height: 24)
        for height: CGFloat in [0, -900, .nan, .infinity] {
            #expect(StatusItemLocator.appKitFrame(fromAccessibilityFrame: frame, primaryScreenHeight: height) == nil)
        }
    }

    private func convert(_ frame: CGRect) -> CGRect? {
        StatusItemLocator.appKitFrame(fromAccessibilityFrame: frame, primaryScreenHeight: 900)
    }
}
