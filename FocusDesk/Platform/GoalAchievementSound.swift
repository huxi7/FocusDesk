/**
 * [INPUT]: 依赖 Foundation 的 PCM 数据与 AppKit.NSSound 的异步播放。
 * [OUTPUT]: 提供 GoalAchievementSound，预载并播放一次达成音效；提供双声道 WAV 供静默验收。
 * [POS]: 达成小卡的声音出口。三个软槌音沿 D 大调上行，落在主音上；低八度的和声随后浮现，自然衰减。
 *        三声的时刻对齐圆章填实与对勾收笔，由验收与 CelebrationAnimation 核对。
 *        只叠加衰减正弦，不做饱和、压缩与回声；峰值对齐系统提示音，不比系统声音更响。
 *        播放走当前系统输出设备与音量，不读取或修改系统设置，不连接网络。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit

@MainActor
final class GoalAchievementSound {
    static let duration: TimeInterval = 1.8
    static let sampleRate = 44_100
    static let channelCount = 2
    /// 采样峰值。按它归一化后，最响 200 毫秒的均方根约为 -19 dBFS，介于系统提示音 Glass 与 Hero 之间。
    /// 最终响度由系统输出音量决定。
    static let peakLevel = 0.25
    /// 末尾淡出的时长。此前音量已经自然衰减，淡出只保证收在零点。
    private static let fadeOut: TimeInterval = 0.3
    private let sound: NSSound?

    init() {
        sound = NSSound(data: Self.waveData)
        sound?.loops = false
    }

    func play() {
        guard let sound else { return }
        if sound.isPlaying { sound.stop() }
        sound.currentTime = 0
        sound.play()
    }

    // MARK: - 乐句，只生成一次

    /// 一个发声。pan 取 -1 至 1，等功率分配到左右声道。
    private struct Voice {
        let frequency: Double
        let start: TimeInterval
        let decay: TimeInterval
        let leftGain: Double
        let rightGain: Double

        init(frequency: Double, start: TimeInterval, gain: Double, pan: Double, decay: TimeInterval) {
            self.frequency = frequency
            self.start = start
            self.decay = decay
            leftGain = gain * sqrt((1 - pan) / 2)
            rightGain = gain * sqrt((1 + pan) / 2)
        }
    }

    /// 主音 D5。其余音按纯律整数比取值，和弦没有拍频。
    private static let root = 587.330
    /// 三声相对音效起点的时刻。第一声对齐圆章填实，第三声对齐对勾收笔。
    static let strikeOffsets: [TimeInterval] = [0, 0.16, 0.33]
    /// 三度、五度、主音依次上行，一声比一声响，落在主音上：旋律到达，而不是悬着。
    private static let strikes = [
        Voice(frequency: root * 5 / 8, start: strikeOffsets[0], gain: 0.6, pan: -0.3, decay: 0.42),
        Voice(frequency: root * 3 / 4, start: strikeOffsets[1], gain: 0.78, pan: 0.3, decay: 0.5),
        Voice(frequency: root, start: strikeOffsets[2], gain: 1, pan: 0, decay: 0.58)
    ]
    /// 余韵：第三声落下时，低八度的主音托住和弦，五度与高处的三度缓慢浮现。
    private static let glow = [
        Voice(frequency: root / 2, start: strikeOffsets[2], gain: 0.26, pan: -0.35, decay: 0.6),
        Voice(frequency: root * 3 / 4, start: strikeOffsets[2], gain: 0.12, pan: 0.35, decay: 0.6),
        Voice(frequency: root * 5 / 4, start: strikeOffsets[2], gain: 0.08, pan: 0, decay: 0.5)
    ]

    static let waveData: Data = {
        let count = Int(Double(sampleRate) * duration)
        var samples = [Double]()
        samples.reserveCapacity(count * channelCount)
        var peak = 0.0
        for index in 0..<count {
            let time = Double(index) / Double(sampleRate)
            let tail = smooth(min(1, max(0, (duration - time) / fadeOut)))
            var left = 0.0
            var right = 0.0
            for voice in strikes {
                let note = mallet(time: time - voice.start, frequency: voice.frequency, decay: voice.decay)
                left += note * voice.leftGain
                right += note * voice.rightGain
            }
            for voice in glow {
                let note = swell(time: time - voice.start, frequency: voice.frequency, decay: voice.decay)
                left += note * voice.leftGain
                right += note * voice.rightGain
            }
            samples.append(left * tail)
            samples.append(right * tail)
            peak = max(peak, abs(left * tail), abs(right * tail))
        }
        let scale = peakLevel / max(peak, 0.001)
        var pcm = Data(capacity: samples.count * 2)
        for sample in samples {
            append(Int16((sample * scale * Double(Int16.max)).rounded()), to: &pcm)
        }
        var result = Data()
        result.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + pcm.count), to: &result)
        result.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16), to: &result)
        append(UInt16(1), to: &result)
        append(UInt16(channelCount), to: &result)
        append(UInt32(sampleRate), to: &result)
        append(UInt32(sampleRate * channelCount * 2), to: &result)
        append(UInt16(channelCount * 2), to: &result)
        append(UInt16(16), to: &result)
        result.append(contentsOf: "data".utf8)
        append(UInt32(pcm.count), to: &result)
        result.append(pcm)
        return result
    }()

    /// 软槌音。基音衰减最慢；八度与十二度泛音只在起音处提供亮度，随后让出，尾音趋近纯音。
    /// 四倍频是短促的槌击感，五十毫秒内消失。起音七毫秒，没有咔哒声。
    private static func mallet(time: Double, frequency: Double, decay: TimeInterval) -> Double {
        guard time >= 0 else { return 0 }
        let attack = smooth(min(1, time / 0.007))
        let phase = 2 * Double.pi * frequency * time
        let fundamental = sin(phase) * exp(-time / decay)
        let octave = 0.2 * sin(2 * phase) * exp(-time / (decay * 0.45))
        let twelfth = 0.05 * sin(3 * phase) * exp(-time / (decay * 0.22))
        let strike = 0.07 * sin(4 * phase) * exp(-time / 0.05)
        return (fundamental + octave + twelfth + strike) * attack
    }

    /// 余韵的纯音。缓慢浮现后衰减，不带起音。
    private static func swell(time: Double, frequency: Double, decay: TimeInterval) -> Double {
        guard time >= 0 else { return 0 }
        return sin(2 * Double.pi * frequency * time) * (1 - exp(-time / 0.12)) * exp(-time / decay)
    }

    private static func smooth(_ value: Double) -> Double { value * value * (3 - 2 * value) }

    private static func append<Value: FixedWidthInteger>(_ value: Value, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }
}
