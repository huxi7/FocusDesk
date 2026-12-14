/**
 * [INPUT]: 依赖 L10n、AppKit 非激活面板、StatusPanelContainer 玻璃、CelebrationCard 与 GoalAchievementSound。
 *          读取系统“减少动态效果”设置与菜单栏所在屏幕的可见区域。
 * [OUTPUT]: 提供 CelebrationCardHost，实现 CelebrationPresenting：小卡淡入，满环时播放音效，停留后淡出；
 *           提供纯位置函数 cardFrame 与停止方法。
 * [POS]: Platform 的达成小卡宿主。与提醒、仪式共用玻璃和原生内容层轮廓，窗口各自独立。
 *        小卡忽略鼠标，不能成为 key 或 main，不激活应用，不改变任何窗口的焦点。
 *        同一时刻只有一张卡：重播先终止原生透明度过渡，再从头播放。
 *        旧计时与音效等待都不能影响新卡。
 *        三种文案共用尺寸与停留时长，音效、计时与屏幕区域可注入。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI

@MainActor
final class CelebrationCardHost: CelebrationPresenting {
    struct Timing: Sendable {
        /// 全部庆祝共用停留时长，覆盖完整动画与完成态阅读。
        var dwell: Duration = CelebrationAnimation.dwell
        /// 淡入淡出的时长。零表示直接出现与消失。
        var fade: TimeInterval = CelebrationAnimation.fadeDuration
        /// 音效和对勾使用同一个完成时刻。
        var soundDelay: TimeInterval = CelebrationAnimation.soundStart
    }

    /// 计时方式。测试注入可控的等待，不依赖真实时间。
    typealias Sleeper = @MainActor (Duration) async throws -> Void

    /// 小卡与可见区域右缘、上缘的距离，与系统通知横幅相近。
    static let screenMargin: CGFloat = 16

    let panel: NSPanel = CelebrationPanel()
    /// 正在显示的庆祝；收起后为 nil。
    private(set) var current: Celebration?
    private let timing: Timing
    private let sleep: Sleeper
    private let soundSleep: Sleeper
    private let playSound: @MainActor () -> Void
    private let visibleFrame: @MainActor () -> NSRect?
    private let reducesMotion: @MainActor () -> Bool
    private var container: StatusPanelContainer?
    private var dismissal: Task<Void, Never>?
    private var soundCue: Task<Void, Never>?
    /// 玻璃固定位置。淡入淡出不移动窗口，不改变内容提案与圆角。
    private var restingFrame: NSRect?
    /// 每次呈现换一个标识：旧的计时与淡出回来时不能收走新的卡。
    private var presentationID = UUID()

    private var animates: Bool { timing.fade > 0 && !reducesMotion() }

    init(timing: Timing = Timing(),
         sleep: @escaping Sleeper = { try await Task.sleep(for: $0) },
         visibleFrame: @escaping @MainActor () -> NSRect? = { NSScreen.screens.first?.visibleFrame },
         reducesMotion: @escaping @MainActor () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
         playSound: (@MainActor () -> Void)? = nil,
         soundSleep: @escaping Sleeper = { try await Task.sleep(for: $0) }) {
        self.timing = timing
        self.sleep = sleep
        self.visibleFrame = visibleFrame
        self.reducesMotion = reducesMotion
        self.soundSleep = soundSleep
        if let playSound { self.playSound = playSound }
        else {
            // 在呈现前载入短音效，满环时只发起异步播放。
            let sound = GoalAchievementSound()
            self.playSound = { sound.play() }
        }
    }

    // MARK: - 呈现

    func presentCelebration(_ celebration: Celebration) {
        guard let visible = visibleFrame() else { return }
        dismissal?.cancel()
        soundCue?.cancel()
        stopTransition()
        presentationID = UUID()
        let startedAt = Date()
        // 新身份从零重播整套动画；宿主与内容共用同一减少动态效果设置。
        let content = AnyView(CelebrationCard(celebration: celebration, reduceMotionOverride: reducesMotion(),
                                              animationStart: startedAt).id(presentationID))
        if let container {
            container.setContent(content)
        } else {
            let container = StatusPanelContainer(content: content)
            self.container = container
            panel.contentViewController = container
        }
        current = celebration
        place(in: visible)
        fadeIn()
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: CelebrationCard.accessibilityText(for: celebration),
            .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
        scheduleDismissal(after: timing.dwell)
        scheduleSound(startedAt: startedAt)
    }

    /// 取消计时并立即收起。应用退出与重新装配时调用。
    func stop() {
        dismissal?.cancel()
        dismissal = nil
        soundCue?.cancel()
        soundCue = nil
        presentationID = UUID()
        hide()
    }

    /// 停留结束后淡出再撤下窗口。等待淡出也走注入的计时方式，不依赖动画回调。
    private func scheduleDismissal(after dwell: Duration) {
        let token = presentationID
        dismissal = Task { [weak self, sleep] in
            do {
                try await sleep(dwell)
                guard let self, self.presentationID == token else { return }
                if self.animates {
                    self.fadeOut()
                    try await sleep(.seconds(self.timing.fade))
                }
            } catch { return }
            guard let self, !Task.isCancelled, self.presentationID == token else { return }
            self.hide()
        }
    }

    private func hide() {
        soundCue?.cancel()
        soundCue = nil
        stopTransition()
        current = nil
        panel.orderOut(nil)
        if let restingFrame { panel.setFrame(restingFrame, display: false) }
    }

    /// 卡片、动画与音效共用呈现身份。停止、自动退场或重播都取消旧音效。
    private func scheduleSound(startedAt: Date) {
        let token = presentationID
        let delay = reducesMotion() ? 0 : max(0, timing.soundDelay - Date().timeIntervalSince(startedAt))
        soundCue = Task { [weak self, soundSleep, playSound] in
            do { try await soundSleep(.seconds(delay)) }
            catch { return }
            guard let self, !Task.isCancelled, self.presentationID == token, self.panel.isVisible else { return }
            playSound()
        }
    }

    // MARK: - 位置

    private func place(in visible: NSRect) {
        guard let container else { return }
        let size = container.hosting.sizeThatFits(in: visible.size)
        let frame = Self.cardFrame(contentSize: size, visibleFrame: visible)
        restingFrame = frame
        guard panel.frame != frame else { return }
        panel.setFrame(frame, display: panel.isVisible)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.invalidateShadow()
    }

    /// 玻璃可见区域的矩形：贴近可见区域右上角，四边留出 screenMargin。
    /// 内容超过可见区域时收缩到可见区域之内。窗口与玻璃使用同一矩形。
    static func cardFrame(contentSize: NSSize, visibleFrame: NSRect) -> NSRect {
        let width = min(max(1, ceil(contentSize.width)), visibleFrame.width)
        let height = min(max(1, ceil(contentSize.height)), visibleFrame.height)
        let x = max(visibleFrame.minX, visibleFrame.maxX - screenMargin - width)
        let y = max(visibleFrame.minY, visibleFrame.maxY - screenMargin - height)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    // MARK: - 安静淡入淡出

    /// 普通属性赋值不会取消原生 animator。零时长的新目标明确终止在途过渡。
    private func stopTransition() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
    }

    /// 玻璃与系统投影不位移。轻弹只发生在环内，不改变焦点或窗口尺寸。
    private func fadeIn() {
        guard animates, let restingFrame else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            return
        }
        panel.alphaValue = 0
        panel.setFrame(restingFrame, display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = timing.fade
            panel.animator().alphaValue = 1
        }
    }

    private func fadeOut() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = timing.fade
            panel.animator().alphaValue = 0
        }
    }
}

/// 只用于显示：忽略鼠标，不成为 key 或 main。层级与空间行为和提醒浮窗一致。
private final class CelebrationPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        // 出现与消失由宿主淡入淡出，不叠加系统窗口动画。
        animationBehavior = .none
        isMovable = false
        isExcludedFromWindowsMenu = true
        title = L10n.text("\(AppIdentity.current.displayName) 达成小卡", "\(AppIdentity.current.displayName) Goal reached")
        identifier = NSUserInterfaceItemIdentifier("celebration.panel")
    }
}
