/**
 * [INPUT]: 依赖 ScreenCaptureKit 的窗口合成、AppKit 测试窗口与 FocusDesign 的圆角。
 * [OUTPUT]: 提供副浮窗的合成截图与四角锐边检测，截图保留真实系统阴影。
 * [POS]: 仪式、提醒与庆祝共用的视觉验收边界。只捕获被测面板与同一灰色背景。
 *        极角透明不足以证明外缘正确；检测沿窗口矩形出现的亮度跳变。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import ScreenCaptureKit
import Testing
@testable import FocusDesk

@MainActor
enum PanelChromeCapture {
    /// 截图四边保留外投影；测试背景再多留一圈。
    private static let captureMargin: CGFloat = 24
    private static let backdropMargin: CGFloat = 48
    /// 两点相距 2 点。正常柔影的亮度变化低于 5%。
    private static let contrastLimit = 0.05

    static func capture(_ panel: NSPanel, to output: URL) async throws {
        let screen = try #require(NSScreen.main)
        panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - panel.frame.width / 2,
                                     y: screen.visibleFrame.midY - panel.frame.height / 2))
        let backdrop = NSWindow(contentRect: panel.frame.insetBy(dx: -backdropMargin, dy: -backdropMargin),
                                styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.hasShadow = false
        backdrop.backgroundColor = NSColor(calibratedWhite: 0.94, alpha: 1)
        defer { backdrop.close() }
        backdrop.orderFrontRegardless()
        panel.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(300))
        #expect(panel.hasShadow, "验收保留系统阴影，不能靠关闭阴影隐藏错误")

        let share = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let window = try #require(share.windows.first { $0.windowID == CGWindowID(panel.windowNumber) })
        let background = try #require(share.windows.first { $0.windowID == CGWindowID(backdrop.windowNumber) })
        let displayID = try #require(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID)
        let display = try #require(share.displays.first { $0.displayID == displayID })
        let filter = SCContentFilter(display: display, including: [background, window])
        let bounds = window.frame.insetBy(dx: -captureMargin, dy: -captureMargin)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = false
        config.ignoreShadowsDisplay = false
        config.sourceRect = bounds.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(bounds.width * screen.backingScaleFactor)
        config.height = Int(bounds.height * screen.backingScaleFactor)
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let bitmap = NSBitmapImageRep(cgImage: image)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: output)
        try checkCorners(bitmap, bounds: bounds.size, name: output.lastPathComponent)
    }

    /// 在每个圆角之外，沿矩形的横边与竖边各检查一次。
    /// 比较近邻像素，不把正常的圆角轮廓或柔影当作错误。
    private static func checkCorners(_ bitmap: NSBitmapImageRep, bounds: NSSize, name: String) throws {
        let scale = CGFloat(bitmap.pixelsWide) / bounds.width
        let near = captureMargin * scale
        let farX = CGFloat(bitmap.pixelsWide) - near
        let farY = CGFloat(bitmap.pixelsHigh) - captureMargin * CGFloat(bitmap.pixelsHigh) / bounds.height
        let along = FocusDesign.PanelSpace.cornerRadius * 0.1 * scale
        let across = scale
        var contrasts: [Double] = []
        for x in [near + scale / 2, farX - scale / 2] {
            for y in [near + along, farY - along] {
                contrasts.append(try contrast(bitmap, from: NSPoint(x: x - across, y: y),
                                              to: NSPoint(x: x + across, y: y)))
            }
        }
        for y in [near + scale / 2, farY - scale / 2] {
            for x in [near + along, farX - along] {
                contrasts.append(try contrast(bitmap, from: NSPoint(x: x, y: y - across),
                                              to: NSPoint(x: x, y: y + across)))
            }
        }
        let peak = contrasts.max() ?? 0
        #expect(peak < contrastLimit, "\(name) 的圆角外出现矩形锐边，亮度跳变 \(peak)")
        print("Chrome \(name): key \(NSApp.keyWindow != nil), corner contrast \(peak)")
    }

    private static func contrast(_ bitmap: NSBitmapImageRep, from first: NSPoint, to second: NSPoint) throws -> Double {
        func luminance(at point: NSPoint) throws -> Double {
            let color = try #require(bitmap.colorAt(x: Int(point.x), y: Int(point.y))?.usingColorSpace(.sRGB))
            return Double(color.redComponent * 0.2126 + color.greenComponent * 0.7152 + color.blueComponent * 0.0722)
        }
        return try abs(luminance(at: first) - luminance(at: second))
    }
}
