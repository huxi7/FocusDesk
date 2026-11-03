/**
 * [INPUT]: 依赖 Foundation 日期与 Darwin 持续时钟。
 * [OUTPUT]: 提供可注入 FocusClock 和 ClockReading。
 * [POS]: 隔离真实时间；持续时钟包含睡眠以识别墙上时间跳变。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Darwin

struct ClockReading: Sendable {
    var wall: Date
    var continuous: TimeInterval
}

@MainActor
protocol FocusClock {
    func read() -> ClockReading
}

@MainActor
struct SystemFocusClock: FocusClock {
    func read() -> ClockReading {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        let seconds = Double(mach_continuous_time()) * Double(info.numer) / Double(info.denom) / 1_000_000_000
        return ClockReading(wall: Date(), continuous: seconds)
    }
}

enum TimingPolicy {
    static let checkpointInterval: TimeInterval = 30
    static let clockJumpTolerance: TimeInterval = 5
    // JSON Unix 毫秒与 Date 参考纪元转换会产生亚毫秒浮点误差。
    static let serializationTolerance: TimeInterval = 0.001
}
