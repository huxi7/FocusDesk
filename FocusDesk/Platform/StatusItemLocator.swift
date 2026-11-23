/**
 * [INPUT]: 依赖公开 AX API 的自身菜单栏树与 AppKit 的主屏高度。
 * [OUTPUT]: 提供自身唯一状态项的屏幕矩形，以及 AX 到 AppKit 的纯坐标换算。
 * [POS]: 平台定位边界。查询失败或状态项不唯一时返回 nil，由宿主选择回退位置。
 *        不请求辅助功能权限，不读取其他进程，不保存可能过时的位置。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import ApplicationServices

enum StatusItemLocator {
    /// 查询本进程唯一的菜单栏状态项。系统未暴露 AXExtrasMenuBar 时返回 nil。
    @MainActor
    static func ownStatusItemScreenFrame() -> CGRect? {
        // NSScreen.main 随键盘焦点变化；坐标原点必须取 screens 的第一块主屏。
        guard let primaryScreen = NSScreen.screens.first else { return nil }
        let application = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        // 无权限进程仍可读取自身 AX 属性，因此不以 AXIsProcessTrusted 提前拒绝。
        guard let value = attribute(kAXExtrasMenuBarAttribute, of: application),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let menuBar = value as! AXUIElement
        guard let children = attribute(kAXChildrenAttribute, of: menuBar) as? [AXUIElement],
              children.count == 1,
              let item = children.first,
              attribute(kAXRoleAttribute, of: item) as? String == kAXMenuBarItemRole,
              let frame = accessibilityFrame(of: item) else { return nil }
        return appKitFrame(fromAccessibilityFrame: frame, primaryScreenHeight: primaryScreen.frame.height)
    }

    /// AX 原点在主屏左上；AppKit 原点在主屏左下。两者都使用点，不乘屏幕缩放率。
    /// 副屏沿用主屏的坐标原点；位于主屏上方或左侧的坐标允许为负数。
    static func appKitFrame(fromAccessibilityFrame frame: CGRect, primaryScreenHeight: CGFloat) -> CGRect? {
        guard !frame.isNull, !frame.isInfinite,
              primaryScreenHeight.isFinite, primaryScreenHeight > 0,
              frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.size.width.isFinite, frame.size.height.isFinite,
              frame.size.width > 0, frame.size.height > 0 else { return nil }
        let converted = CGRect(x: frame.origin.x, y: primaryScreenHeight - frame.origin.y - frame.height,
                               width: frame.width, height: frame.height)
        guard converted.origin.y.isFinite, converted.maxX.isFinite, converted.maxY.isFinite else { return nil }
        return converted
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func accessibilityFrame(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: element),
              CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(kAXSizeAttribute, of: element),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        let positionValue = position as! AXValue
        let sizeValue = size as! AXValue
        guard AXValueGetType(positionValue) == .cgPoint, AXValueGetType(sizeValue) == .cgSize else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &point),
              AXValueGetValue(sizeValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }
}
