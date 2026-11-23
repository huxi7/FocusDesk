/**
 * [INPUT]: 依赖 SwiftUI.Spring 的弹簧取值；读取呈现秒数与减少动态效果设置。
 * [OUTPUT]: 提供画环、填实、对勾、轻弹与单次波纹的统一帧，以及音效起点和停留时长。
 * [POS]: 达成小卡的纯值编舞，三拍：画满圆环，圆环向内填成实心圆章，对勾落笔。
 *        声音与填实同时开始。不持有视图或时钟。三种事实共用时序，完成后停止取帧。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum CelebrationAnimation {
    static let fadeDuration: TimeInterval = 0.25
    static let ringStart: TimeInterval = fadeDuration
    static let ringDuration: TimeInterval = 0.7
    /// 满环的时刻：轻弹、填实与声音的共同起点。
    static let impactStart = ringStart + ringDuration
    static let anticipationDuration: TimeInterval = 0.1
    static let impactDuration: TimeInterval = 0.42
    /// 填实匀速推进：中心的空洞以恒定速度合上，不在最后几帧残留一个小点。
    static let fillDuration: TimeInterval = 0.16
    /// 对勾晚于填实起笔，笔画始终落在已经填实的区域上。
    static let checkStart = impactStart + 0.1
    static let checkDuration: TimeInterval = 0.24
    static let soundStart = impactStart
    static let rippleStart = impactStart + 0.06
    static let rippleDuration: TimeInterval = 0.6
    static let animationDuration = rippleStart + rippleDuration
    static let dwell: Duration = .milliseconds(4500)

    private static let completionSpring = Spring(duration: impactDuration, bounce: 0.22)

    struct Frame: Equatable, Sendable {
        var ring: Double
        /// 圆环向内加粗的进度。0 是圆环，1 是实心圆章。
        var fill: Double
        var check: Double
        var scale: Double
        var checkScale: Double
        var ripple: Double
        var rippleOpacity: Double

        static let complete = Frame(ring: 1, fill: 1, check: 1, scale: 1, checkScale: 1, ripple: 1, rippleOpacity: 0)
    }

    static func frame(at elapsed: TimeInterval, reduceMotion: Bool = false) -> Frame {
        guard !reduceMotion, elapsed < animationDuration else { return .complete }
        let elapsed = max(0, elapsed)
        let anticipation = smooth(progress(elapsed, after: impactStart - anticipationDuration, duration: anticipationDuration))
        let scale = elapsed < impactStart ? 1 - 0.04 * anticipation
            : 0.96 + completionSpring.value(target: 0.04, initialVelocity: 2.2, time: elapsed - impactStart)
        let check = progress(elapsed, after: checkStart, duration: checkDuration)
        let ripple = progress(elapsed, after: rippleStart, duration: rippleDuration)
        return Frame(ring: smooth(progress(elapsed, after: ringStart, duration: ringDuration)),
                     fill: progress(elapsed, after: impactStart, duration: fillDuration),
                     check: smooth(check), scale: scale, checkScale: 0.9 + 0.1 * smooth(check),
                     ripple: easeOut(ripple), rippleOpacity: sin(.pi * ripple) * (1 - ripple) * 0.4)
    }

    private static func smooth(_ value: Double) -> Double { value * value * (3 - 2 * value) }
    private static func easeOut(_ value: Double) -> Double { 1 - (1 - value) * (1 - value) }
    private static func progress(_ elapsed: TimeInterval, after start: TimeInterval, duration: TimeInterval) -> Double {
        min(1, max(0, (elapsed - start) / duration))
    }
}
