/**
 * [INPUT]: 依赖真实 CelebrationCardHost、共享全尺寸玻璃与 CelebrationCard、可控停留闸门、屏幕之外的可见区域。
 * [OUTPUT]: 验证非激活、退场重播隔离、固定尺寸、轻弹与完成态；静默验证音效同步、取消和双声道波形；
 *           显式启用时输出三种文案、编舞关键帧与真实宿主的浅深色合成。
 * [POS]: Platform 与 Features/Ritual 的原生验收。窗口摆在所有屏幕之外，不打扰正在使用的桌面。
 *        FOCUSDESK_PANEL_RENDER_DIR 启用真实玻璃与外投影验收；默认用例仍在屏幕外。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("达成小卡", .serialized)
@MainActor
struct CelebrationCardTests {
    /// 所有屏幕之外的一块区域。窗口照常上屏排序，但不出现在任何显示器上。
    private static let offscreen = NSRect(x: -40_000, y: -40_000, width: 1_440, height: 900)
    private static let day = CalendarDay(year: 2026, month: 11, day: 12)
    private let daily = Celebration(day: Self.day, streakDays: 3, isFirstAchievement: false)
    private let first = Celebration(day: Self.day, streakDays: 1, isFirstAchievement: true)
    private let milestone = Celebration(day: Self.day, streakDays: 7, isFirstAchievement: false)

    private func makeHost(gate: DwellGate, fade: TimeInterval = 0) -> CelebrationCardHost {
        _ = NSApplication.shared
        var timing = CelebrationCardHost.Timing()
        timing.fade = fade
        return CelebrationCardHost(timing: timing, sleep: { try await gate.sleep($0) },
                                   visibleFrame: { Self.offscreen }, reducesMotion: { false }, playSound: {})
    }

    private func wait(until condition: @MainActor () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: - 窗口行为

    @Test("呈现后面板可见、忽略鼠标、不成为 key 或 main，位于可见区域右上角")
    func presentsWithoutTakingFocus() async throws {
        let gate = DwellGate()
        let host = makeHost(gate: gate)
        defer { host.stop(); gate.releaseAll() }
        let wasActive = NSApp.isActive
        let keyWindow = NSApp.keyWindow
        #expect(!host.panel.isVisible && host.current == nil)

        host.presentCelebration(daily)
        #expect(host.panel.isVisible && host.current == daily)
        #expect(host.panel.ignoresMouseEvents)
        #expect(!host.panel.canBecomeKey && !host.panel.canBecomeMain)
        #expect(!host.panel.isKeyWindow && !host.panel.isMainWindow)
        #expect(NSApp.keyWindow === keyWindow && NSApp.isActive == wasActive)
        #expect(host.panel.styleMask.contains(.nonactivatingPanel))
        #expect(host.panel.level == StatusPanel().level)
        #expect(host.panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]))
        #expect(host.panel.alphaValue == 1)

        // 正文、玻璃与窗口同尺寸，外投影不改变右上角定位。
        let glass = host.panel.frame
        #expect(glass.maxX == Self.offscreen.maxX - CelebrationCardHost.screenMargin)
        #expect(glass.maxY == Self.offscreen.maxY - CelebrationCardHost.screenMargin)
        #expect(glass.width > 80 && glass.height >= 32)
        try await wait { gate.requested.count == 1 }
        #expect(gate.requested == [CelebrationAnimation.dwell])
    }

    @Test("停留结束后自动收起；统一停留覆盖动画与阅读")
    func dismissesAfterDwell() async throws {
        let gate = DwellGate()
        let host = makeHost(gate: gate)
        defer { host.stop(); gate.releaseAll() }
        host.presentCelebration(first)
        try await wait { gate.requested.count == 1 }
        #expect(host.panel.isVisible)
        let dwell = try #require(gate.requested.first)
        #expect(dwell > .seconds(3) && dwell <= .seconds(5))

        gate.release(0)
        try await wait { !host.panel.isVisible }
        #expect(!host.panel.isVisible && host.current == nil)
    }

    @Test("真实计时：注入很短的停留与淡出后自动收起")
    func dismissesWithRealTimer() async throws {
        _ = NSApplication.shared
        let timing = CelebrationCardHost.Timing(dwell: .milliseconds(40), fade: 0.02)
        let host = CelebrationCardHost(timing: timing, visibleFrame: { Self.offscreen }, reducesMotion: { false }, playSound: {})
        defer { host.stop() }
        host.presentCelebration(daily)
        #expect(host.panel.isVisible)
        try await wait { !host.panel.isVisible }
        #expect(!host.panel.isVisible && host.current == nil)
    }

    @Test("显示期间再次呈现：同一张卡替换内容并重新计时，旧计时不收走新卡")
    func representingReplacesContentAndRestartsTimer() async throws {
        let gate = DwellGate()
        let host = makeHost(gate: gate)
        defer { host.stop(); gate.releaseAll() }
        host.presentCelebration(daily)
        try await wait { gate.requested.count == 1 }
        let dailyFrame = host.panel.frame

        host.presentCelebration(milestone)
        try await wait { gate.requested.count == 2 }
        #expect(host.current == milestone)
        #expect(NSApp.windows.filter { $0.identifier?.rawValue == "celebration.panel" && $0.isVisible }.count == 1)
        #expect(host.panel.frame == dailyFrame, "文案不改变尺寸和位置")
        #expect(gate.requested == [CelebrationAnimation.dwell, CelebrationAnimation.dwell])

        // 第一次的计时已取消：放行它不收起新卡。
        gate.release(0)
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(host.panel.isVisible && host.current == milestone)
        gate.release(1)
        try await wait { !host.panel.isVisible }
        #expect(!host.panel.isVisible)
    }

    @Test("退场途中重播：旧退场等待不能收走新卡，整窗最终回到右上角")
    func representingDuringExitPreservesNewCard() async throws {
        let gate = DwellGate()
        let host = makeHost(gate: gate, fade: 0.08)
        defer { host.stop(); gate.releaseAll() }
        let keyWindow = NSApp.keyWindow
        let wasActive = NSApp.isActive
        host.presentCelebration(daily)
        try await wait { gate.requested.count == 1 }
        // 真实停留远长于淡入。先等淡入走完再结束停留，重播只与退场重叠，不与淡入重叠。
        try await wait { abs(host.panel.alphaValue - 1) < 0.001 }
        gate.release(0)
        try await wait { gate.requested.count == 2 }
        #expect(host.panel.isVisible && host.current == daily)

        host.presentCelebration(first)
        try await wait { gate.requested.count == 3 }
        gate.release(1)
        // 原生曲线由系统取帧；等待可见终态，不假设固定休眠已跨过最后一帧。
        try await wait {
            abs(host.panel.alphaValue - 1) < 0.001 &&
            host.panel.frame.maxX == Self.offscreen.maxX - CelebrationCardHost.screenMargin &&
            host.panel.frame.maxY == Self.offscreen.maxY - CelebrationCardHost.screenMargin
        }
        #expect(host.panel.isVisible && host.current == first)
        #expect(abs(host.panel.alphaValue - 1) < 0.001)
        #expect(host.panel.frame.maxX == Self.offscreen.maxX - CelebrationCardHost.screenMargin)
        #expect(host.panel.frame.maxY == Self.offscreen.maxY - CelebrationCardHost.screenMargin)
        #expect(NSApp.keyWindow === keyWindow && NSApp.isActive == wasActive)
        #expect(NSApp.windows.filter { $0.identifier?.rawValue == "celebration.panel" && $0.isVisible }.count == 1)
        gate.release(2)
        try await wait { gate.requested.count == 4 }
        gate.release(3)
        try await wait { !host.panel.isVisible }
        #expect(!host.panel.isVisible && host.current == nil)
    }

    @Test("停止方法取消计时并立即收起；之后可以再次呈现")
    func stopCancelsTimerAndHides() async throws {
        let gate = DwellGate()
        let host = makeHost(gate: gate)
        defer { host.stop(); gate.releaseAll() }
        host.presentCelebration(daily)
        try await wait { gate.requested.count == 1 }
        host.stop()
        #expect(!host.panel.isVisible && host.current == nil)
        gate.release(0)
        host.presentCelebration(daily)
        #expect(host.panel.isVisible)
        try await wait { gate.requested.count == 2 }
        #expect(host.panel.isVisible, "已停止的计时不收走后来的卡")
    }

    @Test("减少动态效果：不走淡入淡出，直接出现与消失")
    func reducedMotionSkipsFade() async throws {
        _ = NSApplication.shared
        let gate = DwellGate()
        let host = CelebrationCardHost(sleep: { try await gate.sleep($0) },
                                       visibleFrame: { Self.offscreen }, reducesMotion: { true }, playSound: {})
        defer { host.stop(); gate.releaseAll() }
        host.presentCelebration(daily)
        #expect(host.panel.isVisible && host.panel.alphaValue == 1)
        try await wait { gate.requested.count == 1 }
        gate.release(0)
        try await wait { !host.panel.isVisible }
        #expect(gate.requested.count == 1, "没有等待淡出")
    }

    @Test("没有屏幕时不呈现")
    func skipsWithoutScreen() {
        _ = NSApplication.shared
        let host = CelebrationCardHost(visibleFrame: { nil }, playSound: {})
        host.presentCelebration(daily)
        #expect(!host.panel.isVisible && host.current == nil)
    }

    // MARK: - 位置函数

    @Test("位置函数：落在可见区域右上角之内；内容再大也不超出可见区域")
    func cardFrameStaysInsideVisibleFrame() {
        let margin = CelebrationCardHost.screenMargin
        // 副屏在主屏左侧时，可见区域的原点为负。
        for visible in [NSRect(x: 0, y: 0, width: 1_512, height: 944), NSRect(x: -1_920, y: 200, width: 1_920, height: 1_055)] {
            let frame = CelebrationCardHost.cardFrame(contentSize: NSSize(width: 180.4, height: 41.2), visibleFrame: visible)
            #expect(frame.size == NSSize(width: 181, height: 42))
            #expect(frame.maxX == visible.maxX - margin && frame.maxY == visible.maxY - margin)
            #expect(visible.contains(frame))

            for size in [NSSize(width: 5_000, height: 40), NSSize(width: 200, height: 5_000),
                         NSSize(width: 5_000, height: 5_000), NSSize(width: visible.width - 4, height: visible.height - 4)] {
                let large = CelebrationCardHost.cardFrame(contentSize: size, visibleFrame: visible)
                #expect(visible.contains(large), "内容 \(size) 超出可见区域")
                #expect(large.width <= visible.width && large.height <= visible.height)
            }
            let empty = CelebrationCardHost.cardFrame(contentSize: .zero, visibleFrame: visible)
            #expect(empty.width >= 1 && empty.height >= 1 && visible.contains(empty))
        }
    }

    // MARK: - 内容

    @Test("达成小卡真实宿主的浅深色外缘与重播",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_PANEL_RENDER_DIR"] != nil))
    func renderHostChrome() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_PANEL_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let gate = DwellGate()
            let host = CelebrationCardHost(timing: .init(fade: 0), sleep: { try await gate.sleep($0) },
                                          visibleFrame: { Self.offscreen }, reducesMotion: { true }, playSound: {})
            defer { host.stop(); gate.releaseAll() }
            host.panel.appearance = NSAppearance(named: appearance)
            for (sampleName, sample) in [("daily", daily), ("first", first), ("milestone", milestone)] {
                host.presentCelebration(sample)
                #expect(!host.panel.isKeyWindow)
                #expect(abs(host.panel.frame.width - CelebrationCard.width) < 1)
                try await PanelChromeCapture.capture(host.panel,
                    to: output.appendingPathComponent("celebration-host-\(name)-\(sampleName).png"))
            }
        }
    }

    @Test("读屏文字只含小卡上的事实")
    func accessibilityTextStatesFacts() {
        #expect(CelebrationCard.accessibilityText(for: daily) == "今日目标达成")
        #expect(CelebrationCard.accessibilityText(for: first) == "今日目标达成，第一次达成每日目标")
        #expect(CelebrationCard.accessibilityText(for: milestone) == "今日目标达成，连续第 7 天")
    }

    @Test("日常、首次与里程碑小卡保持同一尺寸")
    func allCardsHaveSameSize() {
        _ = NSApplication.shared
        let sizes = [daily, first, milestone].map {
            NSHostingView(rootView: CelebrationCard(celebration: $0, reduceMotionOverride: true)).fittingSize
        }
        #expect(sizes.allSatisfy { $0 == sizes[0] })
        #expect(sizes[0].width == CelebrationCard.width)
        #expect(sizes[0].height == CelebrationCard.height)
    }

    @Test("满环前轻收紧；满环时填实并播放声音，对勾落在实心上；完成态有足够阅读时间")
    func animationTimeline() {
        typealias Animation = CelebrationAnimation
        let start = Animation.frame(at: 0)
        #expect(start.ring == 0 && start.fill == 0 && start.check == 0 && start.scale == 1 && start.rippleOpacity == 0)
        #expect(Animation.frame(at: -1) == start)
        let drawingRing = Animation.frame(at: Animation.ringStart + Animation.ringDuration / 2)
        #expect(abs(drawingRing.ring - 0.5) < 0.001 && drawingRing.fill == 0 && drawingRing.check == 0)
        #expect(drawingRing.rippleOpacity == 0)
        let impact = Animation.frame(at: Animation.impactStart)
        #expect(impact.ring == 1 && impact.fill == 0 && abs(impact.scale - 0.96) < 0.001)
        #expect(impact.check == 0 && Animation.soundStart == Animation.impactStart)
        // 对勾起笔点连同半个笔宽，距圆心 8.4 点；空洞半径为 20 × (1 - fill)，起笔时已经小于它。
        let checkBegins = Animation.frame(at: Animation.checkStart)
        #expect(checkBegins.check == 0 && checkBegins.fill > 0.6)
        // 填实匀速：合上前的最后一帧，空洞仍在以整帧的步幅缩小。
        let closing = Animation.frame(at: Animation.impactStart + Animation.fillDuration - 1.0 / 60)
        #expect(1 - closing.fill > 0.09)
        let drawingCheck = Animation.frame(at: Animation.checkStart + Animation.checkDuration / 2)
        #expect(drawingCheck.fill == 1 && drawingCheck.check > 0 && drawingCheck.check < 1)
        #expect(drawingCheck.rippleOpacity > 0)
        let ripple = Animation.frame(at: Animation.rippleStart + Animation.rippleDuration / 2)
        #expect(ripple.ring == 1 && ripple.fill == 1 && ripple.check == 1)
        #expect(ripple.rippleOpacity > 0 && ripple.rippleOpacity < 0.25)
        #expect(Animation.frame(at: Animation.animationDuration + 1) == .complete)
        #expect(Animation.dwell >= .seconds(Animation.animationDuration + 2))
    }

    @Test("轻弹不过度放大，波纹结束后回到稳定完成态")
    func springPeakAndSettling() {
        let frames = stride(from: 0.0, through: CelebrationAnimation.animationDuration, by: 1.0 / 120).map {
            CelebrationAnimation.frame(at: $0)
        }
        #expect(frames.contains { $0.scale > 1.01 }, "满环后的轻弹有明确完成感")
        #expect(frames.allSatisfy { $0.scale >= 0.96 && $0.scale < 1.12 })
        #expect(frames.allSatisfy {
            [$0.ring, $0.fill, $0.check, $0.checkScale, $0.ripple, $0.rippleOpacity].allSatisfy { (0...1).contains($0) }
        })
        let settled = CelebrationAnimation.frame(at: CelebrationAnimation.animationDuration)
        #expect(settled == .complete)
        #expect(settled.scale == 1 && settled.rippleOpacity == 0)
    }

    // MARK: - 音效时序，播放闭包替身保证测试静默

    @Test("声音等待满环，只播放一次；停止后未到的声音取消")
    func soundMatchesCompletionAndCancelsOnStop() async throws {
        let dwell = DwellGate()
        let cue = DwellGate()
        var plays = 0
        let host = CelebrationCardHost(timing: .init(fade: 0), sleep: { try await dwell.sleep($0) },
                                      visibleFrame: { Self.offscreen }, reducesMotion: { false },
                                      playSound: { plays += 1 }, soundSleep: { try await cue.sleep($0) })
        defer { host.stop(); dwell.releaseAll(); cue.releaseAll() }
        host.presentCelebration(daily)
        try await wait { cue.requested.count == 1 }
        #expect(plays == 0, "入场时不提前播放声音")
        let delay = try #require(cue.requested.first)
        #expect(delay <= .seconds(CelebrationAnimation.soundStart) && delay > .seconds(0.8))
        cue.release(0)
        try await wait { plays == 1 }
        #expect(plays == 1 && host.panel.isVisible)
        host.presentCelebration(first)
        try await wait { cue.requested.count == 2 }
        host.stop()
        cue.release(1)
        try await Task.sleep(for: .milliseconds(30))
        #expect(plays == 1, "收起后不补播迟到音效")
    }

    @Test("重播取消旧声音，减少动态效果仍播放一次达成声音")
    func replayCancelsOldSoundAndStaticCardStillSounds() async throws {
        let dwell = DwellGate()
        let cue = DwellGate()
        var plays = 0
        let motion = MotionSetting()
        let host = CelebrationCardHost(timing: .init(fade: 0), sleep: { try await dwell.sleep($0) },
                                      visibleFrame: { Self.offscreen }, reducesMotion: { motion.isReduced },
                                      playSound: { plays += 1 }, soundSleep: { try await cue.sleep($0) })
        defer { host.stop(); dwell.releaseAll(); cue.releaseAll() }
        host.presentCelebration(daily)
        try await wait { cue.requested.count == 1 }
        host.presentCelebration(first)
        try await wait { cue.requested.count == 2 }
        cue.release(0)
        try await Task.sleep(for: .milliseconds(30))
        #expect(plays == 0)
        cue.release(1)
        try await wait { plays == 1 }
        motion.isReduced = true
        host.presentCelebration(milestone)
        try await wait { cue.requested.count == 3 }
        #expect(cue.requested[2] == .zero, "静态完成态不等待动画")
        cue.release(2)
        try await wait { plays == 2 }
        #expect(plays == 2)
    }

    @Test("达成音效双声道可解码，响度对齐系统提示音，起音无咔哒、尾音自然衰减到零；不发出测试声音")
    func soundDataIsGentleAndDecays() throws {
        let data = GoalAchievementSound.waveData
        let sound = try #require(NSSound(data: data))
        #expect(abs(sound.duration - GoalAchievementSound.duration) < 0.01)
        let header = Array(data.prefix(44))
        let channels = Int(header[22]) | Int(header[23]) << 8
        #expect(channels == 2, "立体声 PCM 头部与实际采样一致")
        let bytes = Array(data.dropFirst(44))
        let samples = stride(from: 0, to: bytes.count, by: 2).map { index in
            Double(Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8)) / Double(Int16.max)
        }
        let rate = GoalAchievementSound.sampleRate
        #expect(samples.count == Int(Double(rate) * GoalAchievementSound.duration) * channels)
        let peak = samples.map(abs).max() ?? 0
        #expect(abs(peak - GoalAchievementSound.peakLevel) < 0.01, "峰值按系统提示音的水平归一化")
        #expect(peak < 0.55, "不比系统提示音更响")
        let left = stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
        let right = stride(from: 1, to: samples.count, by: 2).map { samples[$0] }
        let mono = zip(left, right).map { ($0 + $1) / 2 }
        func rms(_ values: ArraySlice<Double>) -> Double {
            sqrt(values.reduce(0) { $0 + $1 * $1 } / Double(values.count))
        }
        #expect(left != right, "左右声道保留空间层次")
        #expect(rms(mono[...]) > 0.85 * rms(samples[...]), "单声道输出不抵消主体")
        // 起音：从零开始，前一毫秒仍然很轻。相邻采样的跳变有限，没有咔哒声。
        #expect(samples.prefix(2).allSatisfy { $0 == 0 })
        #expect(mono.prefix(rate / 1000).allSatisfy { abs($0) < 0.02 })
        #expect(zip(mono, mono.dropFirst()).allSatisfy { abs($0 - $1) < 0.08 }, "没有削波与断点")
        // 三声落定之后逐段变轻，最后收在零点。
        let window = rate * 3 / 10
        let windows = (2...5).map { rms(mono[$0 * window..<($0 + 1) * window]) }
        #expect(zip(windows, windows.dropFirst()).allSatisfy { $1 < $0 }, "三声之后只衰减，不再出现第二次提示")
        #expect(rms(mono.suffix(rate / 20)) < 0.002 && samples.suffix(2).allSatisfy { abs($0) < 0.001 })
        if let path = ProcessInfo.processInfo.environment["FOCUSDESK_SOUND_FILE"] {
            try data.write(to: URL(fileURLWithPath: path))
        }
    }

    @Test("三声对齐画面：第一声在填实起点，第二声在对勾转折附近，第三声在对勾收笔")
    func soundStrikesFollowAnimation() {
        typealias Animation = CelebrationAnimation
        let strikes = GoalAchievementSound.strikeOffsets.map { Animation.soundStart + $0 }
        #expect(strikes.count == 3 && strikes[0] == Animation.impactStart)
        #expect(strikes[1] > Animation.checkStart && strikes[1] < Animation.checkStart + Animation.checkDuration / 2)
        #expect(abs(strikes[2] - (Animation.checkStart + Animation.checkDuration)) < 0.02)
        #expect(strikes[2] < Animation.animationDuration, "声音的落点在画面编舞之内")
    }

    @Test("减少动态效果在任意时刻都显示完成态，没有波纹")
    func reducedMotionFrame() {
        for elapsed in [0.0, 0.5, 1, 1.5, 2, 4.5] {
            #expect(CelebrationAnimation.frame(at: elapsed, reduceMotion: true) == .complete)
        }
    }

    @Test("达成小卡三种文案的浅色与深色位图",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderCelebrationCards() async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        for (schemeName, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            for (name, celebration) in [("daily", daily), ("first", first), ("streak", milestone)] {
                try await render(CelebrationCard(celebration: celebration, reduceMotionOverride: true), scheme: scheme,
                                 to: output.appendingPathComponent("celebration-\(name)-\(schemeName).png"))
            }
            for (name, elapsed) in [("ring", 0.6), ("anticipation", 0.94), ("fill", 1.03), ("stroke", 1.14),
                                    ("landing", 1.29), ("ripple", 1.4), ("complete", 2.1)] {
                try await render(CelebrationCard(celebration: milestone, reduceMotionOverride: false,
                                                elapsedOverride: elapsed), scheme: scheme,
                                 to: output.appendingPathComponent("celebration-motion-\(name)-\(schemeName).png"))
            }
        }
    }

    /// 离屏画不出玻璃。用窗口底色与浮窗圆角代替，只确认字号、间距与比例。
    private func render(_ card: CelebrationCard, scheme: ColorScheme, to url: URL) async throws {
        let shape = RoundedRectangle(cornerRadius: FocusDesign.PanelSpace.cornerRadius)
        let content = card
            .background(Color(nsColor: .windowBackgroundColor), in: shape)
            .overlay { shape.strokeBorder(.separator) }
            .padding(FocusDesign.PanelSpace.edge)
            .background(Color(nsColor: .underPageBackgroundColor))
            .environment(\.colorScheme, scheme).environment(\.locale, Locale(identifier: "zh_CN"))
        let hosting = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        window.setContentSize(hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.bounds.width > 0 && hosting.bounds.height > 0)
        let image = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: image)
        try #require(image.representation(using: .png, properties: [:])).write(to: url)
    }

    @MainActor
    private final class MotionSetting {
        var isReduced = false
    }
}

/// 可控的停留计时：记录每次请求的时长，由用例逐个放行。被取消的等待放行后抛出取消错误。
@MainActor
private final class DwellGate {
    private(set) var requested: [Duration] = []
    private var waiters: [CheckedContinuation<Void, Never>?] = []

    func sleep(_ duration: Duration) async throws {
        requested.append(duration)
        await withCheckedContinuation { waiters.append($0) }
        try Task.checkCancellation()
    }

    func release(_ index: Int) {
        guard waiters.indices.contains(index) else { return }
        waiters[index]?.resume()
        waiters[index] = nil
    }

    func releaseAll() {
        for index in waiters.indices { release(index) }
    }
}
