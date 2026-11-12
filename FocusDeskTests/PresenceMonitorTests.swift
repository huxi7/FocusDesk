/**
 * [INPUT]: 依赖 PresenceMonitor、TestClock 与本文件的假系统信号、假轮询器。
 * [OUTPUT]: 验证初始在场、空闲边界、系统事件、时间异常和监听生命周期。
 * [POS]: 在场服务的隔离验收。不读取真实输入、屏幕状态或会话状态。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("在场平台服务")
@MainActor
struct PresenceMonitorTests {
    @Test("初始状态读取空闲秒数，恰好两分钟为离开", arguments: [0.0, 119.999, 120.0, 600.0])
    func initialIdle(_ idle: TimeInterval) {
        let rig = PresenceRig(idle: idle)
        #expect(rig.monitor.current.state == (idle < 120 ? .present : .away))
        #expect(rig.monitor.current.date == rig.clock.read().wall.addingTimeInterval(idle < 120 ? 0 : -idle))
        #expect(rig.signals.startCalls == 0)
        #expect(rig.polling.startCalls == 0)
    }

    @Test("每个系统阻断条件都参与初始状态", arguments: [0, 1, 2, 3])
    func initialConditions(_ blocker: Int) {
        let signals = FakePresenceSignals()
        switch blocker {
        case 0: signals.conditions.isLocked = true
        case 1: signals.conditions.isScreenAwake = false
        case 2: signals.conditions.isSleeping = true
        default: signals.conditions.isSessionActive = false
        }
        let clock = TestClock()
        let monitor = PresenceMonitor(clock: clock, signals: signals, polling: FakePresencePolling())
        #expect(monitor.current == PresenceEvent(date: clock.read().wall, state: .away))
    }

    @Test("空闲离开回溯最后输入，回来保留检测时刻")
    func idleBoundaryAndBackdating() {
        let rig = PresenceRig(idle: 100)
        let lastInput = rig.clock.read().wall.addingTimeInterval(-100)
        rig.monitor.start()
        rig.advance(19.999, idle: 119.999)
        #expect(rig.events.isEmpty)
        rig.advance(0.001, idle: 120)
        #expect(rig.events == [PresenceEvent(date: lastInput, state: .away)])
        rig.advance(20, idle: 140)
        #expect(rig.events.count == 1)
        rig.advance(20, idle: 3)
        #expect(rig.events.last == PresenceEvent(date: rig.clock.read().wall, state: .present))
        rig.advance(20, idle: 23)
        #expect(rig.events.count == 2)
    }

    @Test("锁屏以事件时刻离开，解锁仍检查空闲")
    func lockAndUnlock() {
        let rig = PresenceRig()
        rig.monitor.start()
        rig.clock.advance(10)
        rig.signals.idleSeconds = 500
        rig.signals.emit(.locked)
        #expect(rig.events == [PresenceEvent(date: rig.clock.read().wall, state: .away)])
        rig.signals.emit(.unlocked)
        #expect(rig.events.count == 1)
        rig.advance(20, idle: 0)
        #expect(rig.monitor.current.state == .present)
        rig.signals.emit(.locked)
        rig.signals.emit(.unlocked)
        #expect(rig.monitor.current.state == .present)
    }

    @Test("睡眠、屏幕与会话独立阻断，全部解除后才恢复")
    func overlappingSystemEvents() {
        let rig = PresenceRig()
        rig.monitor.start()
        rig.clock.advance(30)
        rig.signals.emit(.willSleep)
        let departure = rig.clock.read().wall
        rig.signals.emit(.screensSlept)
        rig.signals.emit(.sessionResigned)
        rig.signals.emit(.locked)
        rig.clock.advance(3_600)
        rig.signals.emit(.didWake)
        rig.signals.emit(.screensWoke)
        rig.signals.emit(.unlocked)
        #expect(rig.events == [PresenceEvent(date: departure, state: .away)])
        rig.signals.emit(.sessionBecameActive)
        #expect(rig.events.last == PresenceEvent(date: rig.clock.read().wall, state: .present))
        #expect(rig.events.count == 2)
    }

    @Test("重复信号不重复发事件，停止后排队回调失效")
    func lifecycleAndStaleCallbacks() {
        let rig = PresenceRig()
        rig.monitor.start()
        rig.monitor.start()
        #expect(rig.signals.startCalls == 1)
        #expect(rig.polling.startCalls == 1)
        #expect(rig.polling.interval == 20)
        let oldSignal = rig.signals.receive
        let oldTick = rig.polling.tick
        rig.signals.emit(.sessionResigned)
        rig.signals.emit(.sessionResigned)
        #expect(rig.events.count == 1)
        rig.monitor.stop()
        rig.monitor.stop()
        oldSignal?(.sessionBecameActive)
        oldTick?()
        #expect(rig.events.count == 1)
        #expect(rig.signals.stopCalls == 1)
        #expect(rig.polling.stopCalls == 1)
        rig.monitor.start()
        #expect(rig.events.count == 2)
        oldSignal?(.locked)
        oldTick?()
        #expect(rig.monitor.current.state == .present)
        #expect(rig.signals.startCalls == 2)
        #expect(rig.polling.startCalls == 2)
    }

    @Test("开始前刷新初始系统状态，同步停止不留下轮询")
    func startRefreshAndReentrantStop() {
        let rig = PresenceRig()
        rig.signals.conditions.isLocked = true
        rig.monitor.onChange = { [weak monitor = rig.monitor] _ in monitor?.stop() }
        rig.monitor.start()
        #expect(rig.monitor.current.state == .away)
        #expect(rig.polling.startCalls == 0)
        #expect(rig.signals.stopCalls == 1)
    }

    @Test("订阅建立期间变化的状态进入启动快照")
    func startupSubscriptionWindow() {
        let rig = PresenceRig()
        rig.signals.onStart = { [weak signals = rig.signals] in signals?.conditions.isLocked = true }
        rig.monitor.start()
        #expect(rig.monitor.current.state == .away)
        #expect(rig.events.count == 1)
    }

    @Test("异常空闲读数保守离开，新输入后恢复", arguments: [-1.0, Double.infinity, -Double.infinity, Double.nan])
    func invalidIdle(_ idle: TimeInterval) {
        let rig = PresenceRig()
        rig.monitor.start()
        rig.advance(20, idle: idle)
        #expect(rig.monitor.current == PresenceEvent(date: rig.clock.read().wall, state: .away, resetsHistory: true))
        rig.advance(20, idle: 50)
        #expect(rig.monitor.current.state == .away)
        rig.advance(20, idle: 1)
        #expect(rig.monitor.current.state == .present)
        let initial = PresenceRig(idle: idle)
        #expect(initial.monitor.current.state == .away)
    }

    @Test("墙上时间跳变不回溯未知历史，等待跳变后的输入", arguments: [-3_600.0, 3_600.0])
    func clockJump(_ seconds: TimeInterval) {
        let rig = PresenceRig()
        rig.monitor.start()
        rig.clock.jumpWall(by: seconds)
        rig.polling.fire()
        #expect(rig.monitor.current == PresenceEvent(date: rig.clock.read().wall, state: .away, resetsHistory: true))
        rig.advance(20, idle: 30)
        #expect(rig.monitor.current.state == .away)
        rig.advance(20, idle: 0)
        #expect(rig.monitor.current == PresenceEvent(date: rig.clock.read().wall, state: .present))
    }

    @Test("释放监视器时取消轮询并移除观察者")
    func releaseStopsSources() {
        let signals = FakePresenceSignals()
        let polling = FakePresencePolling()
        var monitor: PresenceMonitor? = PresenceMonitor(clock: TestClock(), signals: signals, polling: polling)
        weak let weakMonitor = monitor
        monitor?.start()
        monitor = nil
        #expect(weakMonitor == nil)
        #expect(signals.stopCalls == 1)
        #expect(polling.stopCalls == 1)
    }

    @Test("离场期间时钟跳变回报历史重置，后续输入不沿用旧离场起点")
    func clockJumpWhileAway() {
        let rig = PresenceRig(idle: 180)
        rig.monitor.start()
        rig.clock.jumpWall(by: 3 * 3600)
        rig.polling.fire()
        let resetAt = rig.clock.read().wall
        #expect(rig.events == [PresenceEvent(date: resetAt, state: .away, resetsHistory: true)])
        rig.advance(20, idle: 0)
        #expect(rig.events.last == PresenceEvent(date: rig.clock.read().wall, state: .present))
    }
}

// MARK: - 假信号与轮询

@MainActor
private final class PresenceRig {
    let clock = TestClock()
    let signals = FakePresenceSignals()
    let polling = FakePresencePolling()
    let monitor: PresenceMonitor
    var events: [PresenceEvent] = []

    init(idle: TimeInterval = 0) {
        signals.idleSeconds = idle
        monitor = PresenceMonitor(clock: clock, signals: signals, polling: polling)
        monitor.onChange = { [weak self] in self?.events.append($0) }
    }

    func advance(_ seconds: TimeInterval, idle: TimeInterval) {
        clock.advance(seconds)
        signals.idleSeconds = idle
        polling.fire()
    }
}

@MainActor
private final class FakePresenceSignals: PresenceSystemSignals {
    var idleSeconds: TimeInterval = 0
    var conditions = PresenceConditions(isLocked: false, isScreenAwake: true,
                                       isSleeping: false, isSessionActive: true)
    var receive: (@MainActor (PresenceSystemEvent) -> Void)?
    var onStart: (() -> Void)?
    var startCalls = 0
    var stopCalls = 0

    func snapshot() -> PresenceConditions { conditions }
    func start(_ receive: @escaping @MainActor (PresenceSystemEvent) -> Void) {
        startCalls += 1
        self.receive = receive
        onStart?()
    }
    func stop() { stopCalls += 1; receive = nil }
    func emit(_ event: PresenceSystemEvent) { receive?(event) }
}

@MainActor
private final class FakePresencePolling: PresencePolling {
    var tick: (@MainActor () -> Void)?
    var interval: TimeInterval?
    var startCalls = 0
    var stopCalls = 0

    func start(every interval: TimeInterval, tick: @escaping @MainActor () -> Void) {
        startCalls += 1
        self.interval = interval
        self.tick = tick
    }
    func stop() { stopCalls += 1; tick = nil }
    func fire() { tick?() }
}
