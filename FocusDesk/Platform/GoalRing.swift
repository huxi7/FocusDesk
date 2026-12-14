/**
 * [INPUT]: 依赖 L10n、AppKit 的按需绘制图像、文字附件与系统语义色；依赖 MenuBarPresentation 的提示样式与等级。
 * [OUTPUT]: 提供目标环图像与文字附件、进度量化档位、提示着色规则、脉冲帧数与辅助功能值。
 * [POS]: 目标环的唯一绘制入口。MenuBarLabel 取图像，StatusItemTitle 取附件，两条路径同形。
 *        图像按档位、着色、脉冲帧缓存。档位不变时返回同一对象，系统按钮收到同一图像，逐秒刷新不重画。
 *        脉冲帧统一用系统强调色，高亮时以选中文字色勾边。两条路径同形，画布与常态相同。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit

enum GoalRing {
    // MARK: - 着色

    enum Tint: Hashable, Sendable {
        /// 模板图像。系统按菜单栏前景色与高亮态着色。
        case template
        /// 属性文字不给附件着色。AppKit 路径显式取正文色。
        case label
        /// AppKit 路径的高亮态，与高亮正文同色。
        case highlighted
        /// 达成脉冲用非模板图像保留系统强调色。
        case accent
        /// 高亮底色与强调色接近时，用选中文字色勾出圆心边缘。
        case accentHighlighted
        case attention
        case critical

        fileprivate var color: NSColor {
            switch self {
            case .template: .black
            case .label: .labelColor
            case .highlighted: .selectedMenuItemTextColor
            case .accent, .accentHighlighted: .controlAccentColor
            case .attention: .systemOrange
            case .critical: .systemRed
            }
        }
    }

    /// 圆点样式的提示由目标环承担，返回提示色。文字变色与常态返回 nil，目标环随前景色。
    static func alertTint(for presentation: MenuBarPresentation) -> Tint? {
        guard presentation.style == .dot else { return nil }
        switch presentation.severity {
        case .normal: return nil
        case .attention: return .attention
        case .critical: return .critical
        }
    }

    // MARK: - 几何

    /// 画布边长。四周各留 1 点给脉冲光环；高度不超过 13 点系统字体的行框。
    static let canvasSide: CGFloat = 14
    /// 目标环外径。
    static let diameter: CGFloat = 12
    /// 圆形外框线宽。
    static let lineWidth: CGFloat = 1.25
    /// 属性文字中画布底边相对基线的偏移。环心落在 13 点字体大写字高的中线，与系统符号的对齐方式一致。
    static let baselineOffset: CGFloat = -2.5
    /// 布局内目标环与文字的间距，接近系统按钮的图标与标题间距。菜单栏内的间距由系统按钮决定。
    static let titleSpacing: CGFloat = 3
    /// 进度量化档数。每档 6 度。
    static let steps = 60

    // MARK: - 脉冲

    /// 每拍复用五个缓存帧，帧号从零起。
    static let pulseFrameCount = 5
    /// 一次达成连续播放三拍，中途不插入常态帧。
    static let pulseBeatCount = 3
    /// 减少动态效果时保留已填满的强调帧。
    static let staticPulseFrame = pulseFrameCount - 1
    /// 高亮态圆心的内描边，不扩大图像尺寸。
    private static let pulseContrastWidth: CGFloat = 0.75
    /// 脉冲起始帧的圆心半径。圆心逐帧长回实心圆。
    private static let pulseCoreStartRadius: CGFloat = 2.5
    /// 光环中线的起始半径。光环领先圆心向外扩散，终点贴近画布边缘。
    private static let pulseHaloStartRadius: CGFloat = 5
    /// 光环到达画布边缘时的线宽与不透明度。
    private static let pulseEndLineWidth: CGFloat = 0.75
    private static let pulseEndAlpha: CGFloat = 0.15

    // MARK: - 量化

    /// 向下取档。只有进度达到 1 才取满档，未达成不显示为实心。
    static func step(for progress: Double) -> Int {
        Int((clamped(progress) * Double(steps) + roundingSlack).rounded(.down))
    }

    /// 辅助功能值。达成前读出百分比，达成后只陈述达成。
    static func accessibilityValue(progress: Double) -> String {
        guard step(for: progress) < steps else { return L10n.text("今日目标已达成", "Daily goal reached") }
        return L10n.text("今日目标 \(min(99, Int((clamped(progress) * 100 + roundingSlack).rounded(.down))))%", "Daily goal \(min(99, Int((clamped(progress) * 100 + roundingSlack).rounded(.down))))%")
    }

    /// 抵消浮点除法的尾差，例如 0.7 × 60 得到 41.999…。
    private static let roundingSlack = 1e-9

    private static func clamped(_ progress: Double) -> Double {
        progress.isNaN ? 0 : min(1, max(0, progress))
    }

    // MARK: - 图像与附件

    /// 同一档位、着色、脉冲帧返回同一个图像对象。
    @MainActor
    static func image(progress: Double, tint: Tint = .template, pulseFrame: Int? = nil, highlighted: Bool = false) -> NSImage {
        let key = Key(progress: progress, tint: tint, pulseFrame: pulseFrame, highlighted: highlighted)
        if let cached = images[key] { return cached }
        let image = render(key)
        images[key] = image
        return image
    }

    /// 属性文字使用的附件。附件随图像缓存，同值标题保持相等，外壳不重复写入。
    @MainActor
    static func attachment(progress: Double, tint: Tint, pulseFrame: Int? = nil, highlighted: Bool = false) -> NSTextAttachment {
        let key = Key(progress: progress, tint: tint, pulseFrame: pulseFrame, highlighted: highlighted)
        if let cached = attachments[key] { return cached }
        let attachment = NSTextAttachment()
        attachment.image = image(progress: progress, tint: tint, pulseFrame: pulseFrame, highlighted: highlighted)
        attachment.bounds = NSRect(x: 0, y: baselineOffset, width: canvasSide, height: canvasSide)
        attachments[key] = attachment
        return attachment
    }

    private struct Key: Hashable, Sendable {
        let step: Int
        let tint: Tint
        let pulseFrame: Int?

        init(progress: Double, tint: Tint, pulseFrame: Int?, highlighted: Bool) {
            let frame = pulseFrame.map { min(max(0, $0), pulseFrameCount - 1) }
            // 脉冲宣告达成。脉冲帧一律以实心圆为底，不随档位变化。
            step = frame == nil ? GoalRing.step(for: progress) : steps
            self.tint = frame == nil ? tint : (highlighted ? .accentHighlighted : .accent)
            self.pulseFrame = frame
        }
    }

    @MainActor private static var images: [Key: NSImage] = [:]
    @MainActor private static var attachments: [Key: NSTextAttachment] = [:]

    // MARK: - 绘制

    /// 按需绘制：系统在每种分辨率与外观下调用绘制块，不生成固定像素位图。
    private static func render(_ key: Key) -> NSImage {
        let image = NSImage(size: NSSize(width: canvasSide, height: canvasSide), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(key, in: rect, context: context)
            return true
        }
        image.isTemplate = key.tint == .template
        // 语义色随外观与对比度变化；非模板图像每次绘制都重新取色。
        if key.tint != .template { image.cacheMode = .never }
        return image
    }

    private static func draw(_ key: Key, in rect: NSRect, context: CGContext) {
        let color = key.tint.color.usingColorSpace(.sRGB) ?? .black
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = diameter / 2
        context.setFillColor(color.withAlphaComponent(1).cgColor)
        context.setStrokeColor(color.withAlphaComponent(1).cgColor)

        if let frame = key.pulseFrame {
            let phase = CGFloat(frame) / CGFloat(pulseFrameCount - 1)
            let width = mix(lineWidth, pulseEndLineWidth, phase)
            layer(context, alpha: color.alphaComponent) {
                let coreRadius = mix(pulseCoreStartRadius, radius, phase)
                context.fillEllipse(in: circle(center, coreRadius))
                if key.tint == .accentHighlighted {
                    let edge = NSColor.selectedMenuItemTextColor.usingColorSpace(.sRGB) ?? .white
                    context.setStrokeColor(edge.cgColor)
                    context.setLineWidth(pulseContrastWidth)
                    context.strokeEllipse(in: circle(center, coreRadius - pulseContrastWidth / 2))
                }
            }
            // ---- 光环领先圆心向画布边缘扩散，逐帧变细变淡 ----
            layer(context, alpha: color.alphaComponent * mix(1, pulseEndAlpha, phase)) {
                context.setLineWidth(width)
                context.strokeEllipse(in: circle(center, mix(pulseHaloStartRadius, (canvasSide - width) / 2, phase)))
            }
            return
        }

        // ---- 语义色自带透明度；整体合成后外框与扇形的重叠处不加深 ----
        layer(context, alpha: color.alphaComponent) {
            guard key.step < steps else {
                context.fillEllipse(in: circle(center, radius))
                return
            }
            context.setLineWidth(lineWidth)
            context.strokeEllipse(in: circle(center, radius - lineWidth / 2))
            guard key.step > 0 else { return }
            // 画布未翻转：从 12 点方向起，顺时针扫过进度对应的角度。
            let sweep = 2 * CGFloat.pi * CGFloat(key.step) / CGFloat(steps)
            context.move(to: center)
            context.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - sweep, clockwise: true)
            context.closePath()
            context.fillPath()
        }
    }

    private static func mix(_ start: CGFloat, _ end: CGFloat, _ phase: CGFloat) -> CGFloat {
        start + (end - start) * phase
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }

    private static func layer(_ context: CGContext, alpha: CGFloat, _ body: () -> Void) {
        context.saveGState()
        context.setAlpha(alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        context.endTransparencyLayer()
        context.restoreGState()
    }
}
