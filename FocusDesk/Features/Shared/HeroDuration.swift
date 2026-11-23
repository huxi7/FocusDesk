/**
 * [INPUT]: 依赖 SwiftUI 的 AttributedString 字体属性；接收已经格式化的时长文字。
 * [OUTPUT]: 提供大号时长 HeroDuration：数字放大，单位缩小并退为次要色。
 * [POS]: 全产品总结性时长的唯一写法。仪式面板、概览本期卡与提醒浮窗的逐秒计数共用它。
 *        只排版，不决定时长格式：调用方传入 TimeMath 或 FocusPresentation 的结果。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum HeroDuration {
    /// 浮窗与仪式面板的数字字号。
    static let panelDigitSize: CGFloat = 40
    /// 工作台卡片内的数字字号；小于浮窗，252 点窄卡容得下“12 小时 59 分”。
    static let cardDigitSize: CGFloat = 32
    /// 单位字号与数字字号之比。
    static let unitRatio: CGFloat = 0.42

    /// 数字与冒号用圆体等宽数字；其余字符是单位，缩小并退为次要色。
    static func styled(_ text: String, digitSize: CGFloat = panelDigitSize) -> AttributedString {
        text.reduce(into: AttributedString()) { result, character in
            var piece = AttributedString(String(character))
            if character.isNumber || character == ":" {
                piece.swiftUI.font = .system(size: digitSize, weight: .medium, design: .rounded).monospacedDigit()
            } else {
                piece.swiftUI.font = .system(size: (digitSize * unitRatio).rounded(), weight: .medium)
                piece.swiftUI.foregroundColor = .secondary
            }
            result += piece
        }
    }
}
