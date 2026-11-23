/**
 * [INPUT]: 依赖 GoalRing 的图像与附件、StatusItemTitle 的属性文字、StatusItemController 的脉冲、MenuBarLabel 与 AppKit 离屏绘制。
 * [OUTPUT]: 验证目标环的量化缓存、位图形态、着色规则、标题结构、标签尺寸、两秒三拍、强调色高亮与串行刷新。
 * [POS]: 菜单栏目标环的唯一验收文件。不创建系统状态项，不启动应用。
 *        设置 FOCUSDESK_RENDER_DIR 时另存放大的对照图，用于人工核对圆度、起点与基线。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import Observation
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("菜单栏目标环", .serialized)
@MainActor
struct GoalRingTests {
    // MARK: - 量化与缓存

    @Test("进度向下取档，越界与非数被钳制")
    func quantization() {
        #expect(GoalRing.step(for: 0) == 0)
        #expect(GoalRing.step(for: 0.3) == 18)
        #expect(GoalRing.step(for: 0.7) == 42)
        #expect(GoalRing.step(for: 0.9999) == GoalRing.steps - 1, "未达成不取满档")
        #expect(GoalRing.step(for: 1) == GoalRing.steps)
        #expect(GoalRing.step(for: -3) == 0)
        #expect(GoalRing.step(for: 7) == GoalRing.steps)
        #expect(GoalRing.step(for: .nan) == 0)
        #expect(GoalRing.image(progress: -3) === GoalRing.image(progress: 0))
        #expect(GoalRing.image(progress: 7) === GoalRing.image(progress: 1))
    }

    @Test("同一档位返回同一个图像对象，跨档、换色与脉冲帧各有独立图像")
    func cache() {
        // 六小时目标下，一秒对应的进度远小于一档。
        let second = 1.0 / (6 * 3_600)
        let image = GoalRing.image(progress: 0.3)
        #expect(GoalRing.image(progress: 0.3 + second) === image, "逐秒刷新不重画")
        #expect(GoalRing.image(progress: 0.3 + 1.0 / Double(GoalRing.steps)) !== image)
        #expect(GoalRing.image(progress: 0.3, tint: .attention) !== image)
        #expect(GoalRing.image(progress: 0.3, tint: .attention) === GoalRing.image(progress: 0.3 + second, tint: .attention))
        let frames = (0..<GoalRing.pulseFrameCount).map { GoalRing.image(progress: 1, pulseFrame: $0) }
        #expect(Set(frames.map(ObjectIdentifier.init)).count == GoalRing.pulseFrameCount)
        #expect(!frames.contains { $0 === GoalRing.image(progress: 1) })
        #expect(GoalRing.image(progress: 0.2, pulseFrame: 2) === frames[2], "脉冲帧不随档位变化")
        #expect(GoalRing.image(progress: 1, pulseFrame: 99) === frames[GoalRing.pulseFrameCount - 1])
        #expect(GoalRing.attachment(progress: 0.3, tint: .label) === GoalRing.attachment(progress: 0.3 + second, tint: .label))
    }

    @Test("辅助功能值陈述百分比，达成后只陈述达成")
    func accessibilityValue() {
        #expect(GoalRing.accessibilityValue(progress: 0) == "今日目标 0%")
        #expect(GoalRing.accessibilityValue(progress: 0.3) == "今日目标 30%")
        #expect(GoalRing.accessibilityValue(progress: 0.7) == "今日目标 70%")
        #expect(GoalRing.accessibilityValue(progress: 0.9999) == "今日目标 99%")
        #expect(GoalRing.accessibilityValue(progress: 1) == "今日目标已达成")
    }

    // MARK: - 位图形态

    @Test("填充比例随进度单调增加；零进度是空心圆框，达成是实心圆")
    func coverage() throws {
        let rasters = try [0, 0.3, 0.7, 1].map { try Raster(GoalRing.image(progress: $0)) }
        let ratios = rasters.map { $0.coverage(radius: GoalRing.diameter / 2) }
        #expect(ratios == ratios.sorted() && Set(ratios).count == ratios.count, "实际比例 \(ratios)")
        #expect(ratios[0] > 0.25 && ratios[0] < 0.45, "零进度保留圆框，不消失")
        #expect(rasters[0].coverage(radius: GoalRing.diameter / 2 - GoalRing.lineWidth - 0.5) == 0, "零进度圆框内部为空")
        #expect(ratios[3] > 0.97, "达成时圆内接近全满")
        for raster in rasters {
            #expect(raster.coverage(inner: GoalRing.diameter / 2 + 0.5, outer: GoalRing.canvasSide) == 0, "常态不画到圆外")
        }
    }

    @Test("扇形从 12 点方向起顺时针填充")
    func sectorDirection() throws {
        let radius = GoalRing.diameter / 4
        func filled(_ progress: Double, clockwiseDegrees: Double) throws -> Bool {
            // 角度从 12 点方向起，顺时针为正。
            let angle = clockwiseDegrees * .pi / 180
            return try Raster(GoalRing.image(progress: progress)).alpha(x: radius * sin(angle), y: radius * cos(angle)) > 0.5
        }
        // 四分之一：只有右上象限被填充。
        #expect(try filled(0.25, clockwiseDegrees: 45))
        for degrees in [135.0, 225, 315] { #expect(try !filled(0.25, clockwiseDegrees: degrees)) }
        // 30% 扫到 108 度，70% 扫到 252 度；12 点左侧始终为空。
        #expect(try filled(0.3, clockwiseDegrees: 10) && filled(0.3, clockwiseDegrees: 100))
        #expect(try !filled(0.3, clockwiseDegrees: 116) && !filled(0.3, clockwiseDegrees: 350))
        #expect(try filled(0.7, clockwiseDegrees: 10) && filled(0.7, clockwiseDegrees: 244))
        #expect(try !filled(0.7, clockwiseDegrees: 260) && !filled(0.7, clockwiseDegrees: 350))
    }

    @Test("常态是模板图像；提示色图像不是模板，主色与系统橙红一致")
    func tint() throws {
        #expect(GoalRing.image(progress: 0.3).isTemplate)
        #expect(!GoalRing.image(progress: 1, pulseFrame: 0).isTemplate)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for (tint, color) in [(GoalRing.Tint.attention, NSColor.systemOrange), (.critical, .systemRed),
                                  (.label, .labelColor), (.highlighted, .selectedMenuItemTextColor), (.accent, .controlAccentColor)] {
                let image = GoalRing.image(progress: 0.7, tint: tint)
                #expect(!image.isTemplate)
                let drawn = try #require(Raster(image, appearance: appearance).dominantColor())
                var expected: [CGFloat] = []
                try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
                    let resolved = color.usingColorSpace(.sRGB)
                    expected = [resolved?.redComponent ?? -1, resolved?.greenComponent ?? -1, resolved?.blueComponent ?? -1]
                }
                for (value, target) in zip(drawn, expected) { #expect(abs(value - target) < 0.03, "\(tint) \(drawn) \(expected)") }
            }
        }
    }

    @Test("脉冲帧与常态同一画布；圆心逐帧长回实心，光环逐帧外扩变淡")
    func pulseFrames() throws {
        let frames = try (0..<GoalRing.pulseFrameCount).map { frame -> Raster in
            let image = GoalRing.image(progress: 1, pulseFrame: frame)
            #expect(image.size == GoalRing.image(progress: 1).size)
            return try Raster(image)
        }
        let ratios = frames.map { $0.coverage(radius: GoalRing.diameter / 2) }
        #expect(ratios == ratios.sorted() && Set(ratios).count == ratios.count, "实际比例 \(ratios)")
        for frame in frames { #expect(frame.alpha(x: 0, y: 0) > 0.99) }
        // 最后一帧的光环贴近画布边缘，且已经变淡。
        let edge = try #require(frames.last).alpha(x: GoalRing.canvasSide / 2 - 0.4, y: 0)
        #expect(edge > 0.05 && edge < 0.5)
        #expect(frames[0].alpha(x: GoalRing.canvasSide / 2 - 0.4, y: 0) < 0.05)
    }

    // MARK: - AppKit 标题

    @Test("有进度时恰好一个图像附件，位于开发前缀之后")
    func titleAttachment() throws {
        for (identity, prefix) in [(AppIdentity.development, "Dev · "), (.production, "")] {
            let title = StatusItemTitle.make(presentation(.normal, progress: 0.3), identity: identity)
            #expect(title.string == "\(prefix)\u{FFFC} 阅读 00:18:08")
            let found = attachments(in: title)
            #expect(found.count == 1)
            #expect(found.first?.location == (prefix as NSString).length)
            #expect(found.first?.attachment.image === GoalRing.image(progress: 0.3, tint: .label))
            let bounds = try #require(found.first?.attachment.bounds)
            #expect(bounds.size == NSSize(width: GoalRing.canvasSide, height: GoalRing.canvasSide))
            // 附件不撑高行框：上下都落在正文字体的升部与降部之内。
            let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            #expect(bounds.minY >= font.descender && bounds.maxY <= font.ascender)
            #expect(title.size().height == StatusItemTitle.make(presentation(.normal), identity: identity).size().height)
        }
        let highlighted = StatusItemTitle.make(presentation(.normal, progress: 0.3), identity: .development, highlighted: true)
        #expect(attachments(in: highlighted).first?.attachment.image === GoalRing.image(progress: 0.3, tint: .highlighted))
    }

    @Test("无进度时与加环之前逐字相同")
    func titleWithoutProgress() {
        for identity in [AppIdentity.production, .development] {
            for style in [ReminderPreferences.AlertStyle.coloredText, .dot] {
                for severity in [ReminderSeverity.normal, .attention, .critical] {
                    for highlighted in [false, true] {
                        let value = presentation(severity, style: style)
                        let title = StatusItemTitle.make(value, identity: identity, highlighted: highlighted, pulseFrame: 2)
                        #expect(title.isEqual(to: legacyTitle(value, identity: identity, highlighted: highlighted)),
                                "\(identity) \(style) \(severity) \(highlighted)")
                        #expect(attachments(in: title).isEmpty)
                    }
                }
            }
        }
    }

    @Test("圆点样式有环时由环取提示色，不再画圆点", arguments: [ReminderSeverity.attention, .critical])
    func dotStyleWithRing(severity: ReminderSeverity) {
        let tint: GoalRing.Tint = severity == .attention ? .attention : .critical
        for highlighted in [false, true] {
            let title = StatusItemTitle.make(presentation(severity, style: .dot, progress: 0.7), identity: .development,
                                             highlighted: highlighted)
            #expect(!title.string.contains("●"))
            #expect(title.string == "Dev · \u{FFFC} 阅读 00:18:08")
            #expect(attachments(in: title).first?.attachment.image === GoalRing.image(progress: 0.7, tint: tint), "高亮时环保留等级颜色")
            let body: NSColor = highlighted ? .selectedMenuItemTextColor : .labelColor
            for index in 0..<title.length { #expect(color(title, at: index) == body) }
        }
        let withoutRing = StatusItemTitle.make(presentation(severity, style: .dot), identity: .development)
        #expect(withoutRing.string == "Dev · ● 阅读 00:18:08", "没有目标环时沿用圆点")
    }

    @Test("文字变色有环时环保持前景色，文字取提示色", arguments: [ReminderSeverity.attention, .critical])
    func coloredTextWithRing(severity: ReminderSeverity) throws {
        let title = StatusItemTitle.make(presentation(severity, progress: 0.7), identity: .development)
        let ring = try #require(attachments(in: title).first)
        #expect(ring.attachment.image === GoalRing.image(progress: 0.7, tint: .label))
        #expect(color(title, at: 0) == .labelColor)
        #expect(color(title, at: ring.location) == .labelColor)
        let alert: NSColor = severity == .attention ? .systemOrange : .systemRed
        for index in (ring.location + 2)..<title.length { #expect(color(title, at: index) == alert) }
    }

    @Test("同一档位的标题相等，逐秒刷新只换文字；脉冲只换附件")
    func titleStability() {
        let second = 1.0 / (6 * 3_600)
        let first = StatusItemTitle.make(presentation(.normal, progress: 0.3), identity: .production)
        let next = StatusItemTitle.make(presentation(.normal, progress: 0.3 + second), identity: .production)
        #expect(first.isEqual(to: next), "同值标题不触发按钮重写")
        var ticked = presentation(.normal, progress: 0.3 + second)
        ticked.text = "阅读 00:18:09"
        let later = StatusItemTitle.make(ticked, identity: .production)
        #expect(attachments(in: later).first?.attachment === attachments(in: first).first?.attachment)
        let done = presentation(.normal, progress: 1)
        let pulsing = StatusItemTitle.make(done, identity: .production, pulseFrame: 2)
        #expect(pulsing.string == StatusItemTitle.make(done, identity: .production).string)
        #expect(attachments(in: pulsing).first?.attachment.image === GoalRing.image(progress: 1, tint: .label, pulseFrame: 2))
    }

    // MARK: - SwiftUI 标签

    @Test("目标环不撑高标签；脉冲帧与换档不改变标签宽度")
    func labelSize() throws {
        let rig = try TestRig()
        func size(_ value: MenuBarPresentation, pulseFrame: Int? = nil) -> NSSize {
            NSHostingView(rootView: MenuBarLabel(controller: rig.controller, now: rig.controller.now, presentation: value,
                                                 pulseFrame: pulseFrame, identity: .production)).fittingSize
        }
        let plain = size(presentation(.normal))
        let ringed = size(presentation(.normal, progress: 0.3))
        #expect(ringed.height == plain.height)
        #expect(abs(ringed.width - plain.width - GoalRing.canvasSide - GoalRing.titleSpacing) < 0.6)
        #expect(size(presentation(.normal, progress: 1)) == ringed)
        for frame in 0..<GoalRing.pulseFrameCount { #expect(size(presentation(.normal, progress: 1), pulseFrame: frame) == ringed) }
        // 圆点样式有环时不画圆点，宽度与常态相同；没有环时圆点占位。
        #expect(size(presentation(.attention, style: .dot, progress: 0.3)) == ringed)
        #expect(size(presentation(.attention, style: .dot)).width > plain.width)
    }

    // MARK: - 达成脉冲

    private var pulseSequenceFrames: [Int?] {
        Array(repeating: [0, 1, 2, 3, 4].map(Optional.some), count: 3).flatMap { $0 } + [nil]
    }

    @Test("默认脉冲两秒三拍，高亮与两条绘制路径保留同一强调色")
    func pulseTimingAndAccent() throws {
        #expect(StatusItemController.pulseDuration == .seconds(2))
        #expect(GoalRing.pulseBeatCount == 3)
        for highlighted in [false, true] {
            let value = presentation(.critical, style: .dot, progress: 1)
            let title = StatusItemTitle.make(value, identity: .production, highlighted: highlighted, pulseFrame: 2)
            let image = GoalRing.image(progress: 1, tint: .critical, pulseFrame: 2, highlighted: highlighted)
            #expect(attachments(in: title).first?.attachment.image === image)
            #expect(image === GoalRing.image(progress: 1, tint: .accent, pulseFrame: 2, highlighted: highlighted))
            #expect(!image.isTemplate)
            #expect(title.size() == StatusItemTitle.make(value, identity: .production, highlighted: highlighted).size())
        }
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let frame = GoalRing.image(progress: 1, pulseFrame: GoalRing.staticPulseFrame, highlighted: true)
            let raster = try Raster(frame, appearance: appearance)
            let center = try #require(raster.rgb(x: 0, y: 0))
            let edge = try #require(raster.rgb(x: 5.5, y: 0))
            try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
                for (actual, semantic) in [(center, NSColor.controlAccentColor), (edge, .selectedMenuItemTextColor)] {
                    let color = semantic.usingColorSpace(.sRGB)!
                    let expected = [color.redComponent, color.greenComponent, color.blueComponent]
                    #expect(zip(actual, expected).allSatisfy { abs($0 - $1) < 0.03 })
                }
            }
        }
    }

    @Test("脉冲按顺序走完各帧后回到常态，不改呈现值")
    func pulseSequence() async throws {
        let (status, recorder) = makeStatus(duration: .milliseconds(150))
        defer { status.stop() }
        let value = presentation(.normal, progress: 1)
        status.render(value)
        status.pulseGoalAchieved()
        #expect(status.state.goalPulseFrame == 0, "第一帧同步出现")
        // 脉冲期间文字照常更新，帧号不被打断。
        var ticked = value
        ticked.text = "阅读 00:18:09"
        status.render(ticked)
        #expect(status.state.goalPulseFrame == 0)
        #expect(status.state.menuBarPresentation == ticked)
        try await wait { recorder.finished }
        #expect(recorder.frames == pulseSequenceFrames)
        #expect(status.state.menuBarPresentation == ticked)
    }

    @Test("脉冲期间再次调用时重新开始，只有一个序列在跑")
    func pulseRestart() async throws {
        let (status, recorder) = makeStatus(duration: .milliseconds(400))
        defer { status.stop() }
        status.pulseGoalAchieved()
        try await wait { recorder.frames.contains(1) }
        status.pulseGoalAchieved()
        try await wait { recorder.finished }
        // 旧序列若仍在运行，会在这段时间内继续写帧。
        try await Task.sleep(for: .milliseconds(500))
        let frames = recorder.frames
        let restart = frames.count - pulseSequenceFrames.count
        try #require(restart > 0)
        #expect(Array(frames[restart...]) == pulseSequenceFrames)
        let head = Array(frames[..<restart])
        #expect(!head.isEmpty && head == Array(0..<head.count).map(Optional.some), "旧序列在重启处中止：\(frames)")
        #expect(status.state.goalPulseFrame == nil)
    }

    @Test("减少动态效果时只显示一个静态强调帧")
    func pulseReducedMotion() async throws {
        let (status, recorder) = makeStatus(duration: .milliseconds(120), reducesMotion: true)
        defer { status.stop() }
        let started = ContinuousClock.now
        status.pulseGoalAchieved()
        try await wait { recorder.finished }
        #expect(recorder.frames == [GoalRing.staticPulseFrame, nil])
        #expect(ContinuousClock.now - started >= .milliseconds(120), "静态帧保持完整时长")
    }

    @Test("停止外壳时取消脉冲并回到常态")
    func pulseStop() async throws {
        let (status, recorder) = makeStatus(duration: .milliseconds(150))
        status.pulseGoalAchieved()
        try await wait { recorder.frames.contains(1) }
        status.stop()
        #expect(status.state.goalPulseFrame == nil)
        try await Task.sleep(for: .milliseconds(250))
        let frames = recorder.frames
        #expect(frames.last == .some(nil) && frames.filter { $0 == nil }.count == 1, "停止后不再写帧：\(frames)")
    }

    // MARK: - 离屏对照图

    @Test("渲染目标环、两条路径的标签与脉冲帧",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderSheets() async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        try renderRings(to: output.appendingPathComponent("goal-ring-shapes.png"))
        let rig = try TestRig()
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            let appearance = try #require(NSAppearance(named: scheme == .light ? .aqua : .darkAqua))
            let labels = VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(samples.enumerated()), id: \.offset) { _, sample in
                    MenuBarLabel(controller: rig.controller, now: rig.controller.now, presentation: sample.value,
                                 pulseFrame: sample.pulseFrame, identity: sample.identity)
                }
            }
            .padding(10)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            try await capture(NSHostingView(rootView: labels), appearance: appearance,
                              to: output.appendingPathComponent("goal-ring-swiftui-\(name).png"))
            try await capture(SheetView(rows: samples.map { sample in
                [false, true].map { StatusItemTitle.make(sample.value, identity: sample.identity, highlighted: $0,
                                                         pulseFrame: sample.pulseFrame) }
            }), appearance: appearance, to: output.appendingPathComponent("goal-ring-appkit-\(name).png"))
            try await capture(buttons(), appearance: appearance, to: output.appendingPathComponent("goal-ring-button-\(name).png"))
        }
    }

    private struct Sample {
        var value: MenuBarPresentation
        var identity = AppIdentity.production
        var pulseFrame: Int? = nil
    }

    private var samples: [Sample] {
        var samples = [0, 0.3, 0.7, 1].map { Sample(value: presentation(.normal, progress: $0)) }
        samples.append(Sample(value: presentation(.normal, progress: 0.3), identity: .development))
        samples.append(Sample(value: MenuBarPresentation(text: "今日 3 小时 40 分", severity: .normal, style: .coloredText,
                                                         accessibilityText: "未开始专注", goalProgress: 0.6)))
        samples.append(Sample(value: presentation(.attention, style: .dot, progress: 0.3), identity: .development))
        samples.append(Sample(value: presentation(.critical, style: .dot, progress: 0.7)))
        samples.append(Sample(value: presentation(.attention, progress: 0.3), identity: .development))
        samples.append(Sample(value: presentation(.critical, progress: 0.7)))
        samples.append(Sample(value: presentation(.normal), identity: .development))
        samples.append(Sample(value: presentation(.attention, style: .dot), identity: .development))
        samples += (0..<GoalRing.pulseFrameCount).map { Sample(value: presentation(.normal, progress: 1), pulseFrame: $0) }
        return samples
    }

    /// 放大的矢量对照：各档位与各脉冲帧，模板、橙、红三行。
    private func renderRings(to url: URL) throws {
        let scale: CGFloat = 12, gap: CGFloat = 4
        let progresses: [Double] = [0, 0.05, 0.3, 0.5, 0.7, 0.95, 1]
        let tints: [GoalRing.Tint] = [.template, .attention, .critical]
        let columns = progresses.count + GoalRing.pulseFrameCount
        let cell = GoalRing.canvasSide + gap
        let size = NSSize(width: CGFloat(columns) * cell + gap, height: CGFloat(tints.count) * cell + gap)
        let context = try bitmapContext(size: size, scale: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        for (row, tint) in tints.enumerated() {
            let images = progresses.map { GoalRing.image(progress: $0, tint: tint) }
                + (0..<GoalRing.pulseFrameCount).map { GoalRing.image(progress: 1, tint: tint, pulseFrame: $0) }
            for (column, image) in images.enumerated() {
                let origin = NSPoint(x: gap + CGFloat(column) * cell, y: size.height - CGFloat(row + 1) * cell)
                let frame = NSRect(origin: origin, size: image.size)
                // 浅灰底标出画布范围，便于核对圆心与留白。
                NSColor(white: 0.93, alpha: 1).setFill()
                frame.fill()
                image.draw(in: frame)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try write(try #require(context.makeImage()), to: url)
    }

    /// 系统菜单栏按钮的近似：图像在前，纯文字标题在后，间距由按钮决定。
    private func buttons() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        for sample in samples where sample.value.goalProgress != nil {
            let prefix = sample.identity == .production ? "" : "Dev · "
            let button = NSButton(title: prefix + sample.value.text, target: nil, action: nil)
            button.isBordered = false
            button.font = .systemFont(ofSize: NSFont.systemFontSize)
            button.image = GoalRing.image(progress: sample.value.goalProgress ?? 0,
                                          tint: GoalRing.alertTint(for: sample.value) ?? .template, pulseFrame: sample.pulseFrame)
            button.imagePosition = .imageLeading
            stack.addArrangedSubview(button)
        }
        return stack
    }

    /// 按窗口的真实像素截图，再以最近邻放大。看到的就是屏幕像素。
    private func capture(_ view: NSView, appearance: NSAppearance, to url: URL) async throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.backgroundColor = .windowBackgroundColor
        window.contentView = view
        defer { window.contentView = nil; window.close() }
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        window.setContentSize(view.fittingSize)
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: bitmap) }
        let source = try #require(bitmap.cgImage)
        let zoom = 4
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: source.width * zoom, height: source.height * zoom,
                                             bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.interpolationQuality = .none
        context.setFillColor(NSColor.windowBackgroundColor.usingColorSpace(.sRGB)?.cgColor ?? .white)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.draw(source, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        try write(try #require(context.makeImage()), to: url)
    }

    private func write(_ image: CGImage, to url: URL) throws {
        try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: url)
    }

    /// 逐行绘制属性文字：左列常态，右列高亮态并衬系统选中底色。
    private final class SheetView: NSView {
        private let rows: [[NSAttributedString]]
        private static let rowHeight: CGFloat = 22
        private static let columnWidth: CGFloat = 190

        init(rows: [[NSAttributedString]]) {
            self.rows = rows
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("不从归档创建") }

        override var isFlipped: Bool { true }
        override var fittingSize: NSSize {
            NSSize(width: Self.columnWidth * 2 + 20, height: CGFloat(rows.count) * Self.rowHeight + 20)
        }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
            for (row, titles) in rows.enumerated() {
                for (column, title) in titles.enumerated() {
                    let origin = NSPoint(x: 10 + CGFloat(column) * Self.columnWidth, y: 10 + CGFloat(row) * Self.rowHeight)
                    let size = title.size()
                    if column == 1 {
                        NSColor.selectedContentBackgroundColor.setFill()
                        NSBezierPath(roundedRect: NSRect(origin: origin, size: size).insetBy(dx: -4, dy: -2), xRadius: 4, yRadius: 4).fill()
                    }
                    title.draw(at: origin)
                }
            }
        }
    }

    // MARK: - 辅助

    private func presentation(_ severity: ReminderSeverity, style: ReminderPreferences.AlertStyle = .coloredText,
                              progress: Double? = nil) -> MenuBarPresentation {
        MenuBarPresentation(text: "阅读 00:18:08", severity: severity, style: style,
                            accessibilityText: "阅读，累计 18 分 8 秒", goalProgress: progress)
    }

    private func color(_ value: NSAttributedString, at index: Int) -> NSColor? {
        value.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
    }

    private func attachments(in title: NSAttributedString) -> [(location: Int, attachment: NSTextAttachment)] {
        var found: [(location: Int, attachment: NSTextAttachment)] = []
        title.enumerateAttribute(.attachment, in: NSRange(location: 0, length: title.length)) { value, range, _ in
            if let attachment = value as? NSTextAttachment { found.append((range.location, attachment)) }
        }
        return found
    }

    /// 加环之前的标题算法，原样保留，作为无进度时的对照。
    private func legacyTitle(_ presentation: MenuBarPresentation, identity: AppIdentity, highlighted: Bool) -> NSAttributedString {
        let prefix = identity == .production ? "" : "Dev · "
        let dot = presentation.style == .dot && presentation.severity != .normal ? "● " : ""
        let title = NSMutableAttributedString(string: prefix + dot + presentation.text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: highlighted ? NSColor.selectedMenuItemTextColor : NSColor.labelColor
        ])
        let color: NSColor
        switch presentation.severity {
        case .normal: return title
        case .attention: color = .systemOrange
        case .critical: color = .systemRed
        }
        if presentation.style == .dot {
            title.addAttributes([
                .foregroundColor: color,
                .font: NSFont.systemFont(ofSize: 8, weight: .medium),
                .baselineOffset: 2
            ], range: NSRange(location: (prefix as NSString).length, length: 1))
        } else if !highlighted {
            let start = (prefix as NSString).length
            title.addAttribute(.foregroundColor, value: color, range: NSRange(location: start, length: title.length - start))
        }
        return title
    }

    /// 正式装配形态的外壳：不创建系统状态项，只推进状态里的脉冲帧。
    private func makeStatus(duration: Duration, reducesMotion: Bool = false) -> (StatusItemController, FrameRecorder) {
        _ = NSApplication.shared
        let status = StatusItemController(identity: .development, usesNativeMenuBar: true, pulseDuration: duration,
                                          reducesMotion: { reducesMotion })
        return (status, FrameRecorder(status.state))
    }

    private func wait(timeout: Duration = .seconds(5), until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            try #require(ContinuousClock.now < deadline, "等待脉冲超时")
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private func bitmapContext(size: NSSize, scale: CGFloat) throws -> CGContext {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                             bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: scale, y: scale)
        return context
    }
}

// MARK: - 脉冲帧记录

/// 记录脉冲帧的每一次变化。观察回调在写入之前触发，下一轮主循环再读取新值。
@MainActor
private final class FrameRecorder {
    private(set) var frames: [Int?] = []
    private let state: StatusPanelState

    var finished: Bool { frames.last.map { $0 == nil } ?? false }

    init(_ state: StatusPanelState) {
        self.state = state
        track()
    }

    private func track() {
        withObservationTracking { _ = state.goalPulseFrame } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.frames.append(self.state.goalPulseFrame)
                self.track()
            }
        }
    }
}

// MARK: - 位图

/// 把图像画进透明 sRGB 位图。坐标以画布中心为原点，单位为点，y 轴向上。
@MainActor
private struct Raster {
    private let side: Int
    private let scale: Int
    private let pixels: [UInt8]

    init(_ image: NSImage, scale: Int = 8, appearance: NSAppearance.Name = .aqua) throws {
        let side = Int(image.size.width) * scale
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                                 bytesPerRow: side * 4, space: space,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        self.side = side
        self.scale = scale
        self.pixels = pixels
    }

    func alpha(x: CGFloat, y: CGFloat) -> Double {
        let column = Int((CGFloat(side) / 2 + x * CGFloat(scale)).rounded(.down))
        let row = Int((CGFloat(side) / 2 - y * CGFloat(scale)).rounded(.down))
        guard (0..<side).contains(column), (0..<side).contains(row) else { return 0 }
        return Double(pixels[(row * side + column) * 4 + 3]) / 255
    }

    /// 单个像素的直通颜色，验证高亮描边与强调色圆心各自保留语义色。
    func rgb(x: CGFloat, y: CGFloat) -> [CGFloat]? {
        let column = Int((CGFloat(side) / 2 + x * CGFloat(scale)).rounded(.down))
        let row = Int((CGFloat(side) / 2 - y * CGFloat(scale)).rounded(.down))
        guard (0..<side).contains(column), (0..<side).contains(row) else { return nil }
        let index = (row * side + column) * 4
        let alpha = CGFloat(pixels[index + 3])
        guard alpha > 0 else { return nil }
        return (0..<3).map { CGFloat(pixels[index + $0]) / alpha }
    }

    /// 圆内不透明像素的占比。
    func coverage(radius: CGFloat) -> Double { coverage(inner: 0, outer: radius) }

    /// 圆环区域内不透明像素的占比。半径单位为点。
    func coverage(inner: CGFloat, outer: CGFloat) -> Double {
        var total = 0, filled = 0
        for row in 0..<side {
            for column in 0..<side {
                let dx = (CGFloat(column) + 0.5 - CGFloat(side) / 2) / CGFloat(scale)
                let dy = (CGFloat(row) + 0.5 - CGFloat(side) / 2) / CGFloat(scale)
                let distance = (dx * dx + dy * dy).squareRoot()
                guard distance >= inner, distance <= outer else { continue }
                total += 1
                if pixels[(row * side + column) * 4 + 3] > 127 { filled += 1 }
            }
        }
        return total == 0 ? 0 : Double(filled) / Double(total)
    }

    /// 着色最重的像素的平均色，已去除预乘。全透明时为 nil。
    func dominantColor() -> [CGFloat]? {
        let strongest = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }.max() ?? 0
        guard strongest > 0 else { return nil }
        var sums = [0.0, 0.0, 0.0], count = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] == strongest {
            for channel in 0..<3 { sums[channel] += Double(pixels[index + channel]) / Double(strongest) }
            count += 1
        }
        return sums.map { CGFloat($0 / count) }
    }
}
