/**
 * [INPUT]: 依赖 FocusClock 双时钟、可注入空闲读数、系统事件与轮询器。
 * [OUTPUT]: 提供 PresenceMonitor、PresenceSystemSignals、PresencePolling 及系统适配器。
 * [POS]: Platform 的粗略在场来源。只读取空闲秒数和系统状态；不读取输入内容或前台应用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import CoreGraphics

// MARK: - 注入边界

struct PresenceConditions: Equatable, Sendable {
    var isLocked: Bool
    var isScreenAwake: Bool
    var isSleeping: Bool
    var isSessionActive: Bool

    var allowsPresence: Bool {
        !isLocked && isScreenAwake && !isSleeping && isSessionActive
    }
}

enum PresenceSystemEvent: Sendable {
    case locked, unlocked, screensSlept, screensWoke
    case willSleep, didWake, sessionResigned, sessionBecameActive
}

@MainActor
protocol PresenceSystemSignals: AnyObject {
    var idleSeconds: TimeInterval { get }
    func snapshot() -> PresenceConditions
    func start(_ receive: @escaping @MainActor (PresenceSystemEvent) -> Void)
    func stop()
}

@MainActor
protocol PresencePolling: AnyObject {
    func start(every interval: TimeInterval, tick: @escaping @MainActor () -> Void)
    func stop()
}

// MARK: - 在场状态

@MainActor
final class PresenceMonitor: PresenceSource {
    static let idleLimit: TimeInterval = 120
    static let sampleInterval: TimeInterval = 20

    private(set) var current: PresenceEvent
    var onChange: ((PresenceEvent) -> Void)?

    private let clock: any FocusClock
    private let signals: any PresenceSystemSignals
    private let polling: any PresencePolling
    private var conditions: PresenceConditions
    private var previousReading: ClockReading
    private var needsInputAfter: TimeInterval?
    private var generation: UUID?

    init(clock: any FocusClock = SystemFocusClock(),
         signals: any PresenceSystemSignals,
         polling: any PresencePolling = SystemPresencePolling()) {
        self.clock = clock
        self.signals = signals
        self.polling = polling
        conditions = signals.snapshot()
        let reading = clock.read()
        previousReading = reading
        let idle = signals.idleSeconds
        let valid = Self.valid(reading) && Self.validIdle(idle)
        let present = valid && conditions.allowsPresence && idle < Self.idleLimit
        let now = reading.wall.timeIntervalSinceReferenceDate.isFinite ? reading.wall : .distantPast
        let date = valid && conditions.allowsPresence && !present
            ? Self.lastInput(now: now, idle: idle) : now
        current = PresenceEvent(date: date, state: present ? .present : .away)
        if !valid { needsInputAfter = reading.continuous.isFinite ? reading.continuous : 0 }
    }

    func start() {
        guard generation == nil else { return }
        let token = UUID()
        generation = token
        signals.start { [weak self] event in
            guard let self, self.generation == token else { return }
            self.receive(event)
        }
        guard generation == token else { return }
        // 先订阅再读快照，覆盖订阅建立期间发生的状态变化。
        conditions = signals.snapshot()
        sample()
        // 回调可以同步 stop；此时不能重新安装轮询。
        guard generation == token else { return }
        polling.start(every: Self.sampleInterval) { [weak self] in
            guard let self, self.generation == token else { return }
            self.sample()
        }
    }

    func stop() {
        guard generation != nil else { return }
        generation = nil
        polling.stop()
        signals.stop()
    }

    isolated deinit {
        polling.stop()
        signals.stop()
    }

    private func receive(_ event: PresenceSystemEvent) {
        switch event {
        case .locked: conditions.isLocked = true
        case .unlocked: conditions.isLocked = false
        case .screensSlept: conditions.isScreenAwake = false
        case .screensWoke: conditions.isScreenAwake = true
        case .willSleep: conditions.isSleeping = true
        case .didWake: conditions.isSleeping = false
        case .sessionResigned: conditions.isSessionActive = false
        case .sessionBecameActive: conditions.isSessionActive = true
        }
        sample()
    }

    private func sample() {
        let reading = clock.read()
        let idle = signals.idleSeconds
        let wallDelta = reading.wall.timeIntervalSince(previousReading.wall)
        let continuousDelta = reading.continuous - previousReading.continuous
        let changedClock = !Self.valid(reading) || !Self.valid(previousReading)
            || continuousDelta < 0 || wallDelta < 0
            || abs(wallDelta - continuousDelta) > TimingPolicy.clockJumpTolerance
        previousReading = reading
        let now = reading.wall.timeIntervalSinceReferenceDate.isFinite ? reading.wall : current.date

        if changedClock || !Self.validIdle(idle) {
            needsInputAfter = reading.continuous.isFinite ? reading.continuous : 0
            transition(to: .away, at: now, resetsHistory: true)
            return
        }
        if let boundary = needsInputAfter {
            // 时钟或读数失真后，只接受异常之后的新输入。
            guard idle < Self.idleLimit, idle <= reading.continuous - boundary else {
                transition(to: .away, at: now)
                return
            }
            needsInputAfter = nil
        }
        guard conditions.allowsPresence else {
            transition(to: .away, at: now)
            return
        }
        if idle >= Self.idleLimit {
            transition(to: .away, at: Self.lastInput(now: now, idle: idle))
        } else {
            // 回来以检测时刻为准，不补计两次采样之间的在场时间。
            transition(to: .present, at: now)
        }
    }

    private func transition(to state: PresenceState, at date: Date, resetsHistory: Bool = false) {
        guard current.state != state || resetsHistory else { return }
        current = PresenceEvent(date: date, state: state, resetsHistory: resetsHistory)
        onChange?(current)
    }

    private static func valid(_ reading: ClockReading) -> Bool {
        reading.wall.timeIntervalSinceReferenceDate.isFinite
            && reading.continuous.isFinite && reading.continuous >= 0
    }

    private static func validIdle(_ idle: TimeInterval) -> Bool { idle.isFinite && idle >= 0 }

    private static func lastInput(now: Date, idle: TimeInterval) -> Date {
        // 拒绝超出 Date 可用范围的历史推断。
        max(.distantPast, now.addingTimeInterval(-idle))
    }
}

// MARK: - 系统适配器

@MainActor
final class SystemPresencePolling: PresencePolling {
    private var task: Task<Void, Never>?

    func start(every interval: TimeInterval, tick: @escaping @MainActor () -> Void) {
        guard task == nil else { return }
        task = Task { @MainActor in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(interval)) }
                catch { return }
                guard !Task.isCancelled else { return }
                tick()
            }
        }
    }

    func stop() { task?.cancel(); task = nil }
    deinit { task?.cancel() }
}

@MainActor
final class SystemPresenceSignals: PresenceSystemSignals {
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []

    var idleSeconds: TimeInterval {
        // SDK 的 kCGAnyInputEventType 是 ~0；Swift 以原始值构造全部事件类型。
        CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                               eventType: CGEventType(rawValue: UInt32.max)!)
    }

    func snapshot() -> PresenceConditions {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let active = session?[kCGSessionOnConsoleKey as String] as? Bool == true
            && session?[kCGSessionLoginDoneKey as String] as? Bool == true
        // SDK 没有锁屏 getter；会话字典的锁屏标志仅用于启动快照。
        // 缺少整个会话时保守判为离开；后续以分布式锁屏事件为准。
        let locked = session?["CGSSessionScreenIsLocked"] as? Bool ?? !active
        // 执行启动快照时进程已可运行；后续睡眠状态由系统事件维护。
        return PresenceConditions(isLocked: locked, isScreenAwake: Self.screenAwake(),
                                  isSleeping: false, isSessionActive: active)
    }

    func start(_ receive: @escaping @MainActor (PresenceSystemEvent) -> Void) {
        guard observations.isEmpty else { return }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, name: .init("com.apple.screenIsLocked"), event: .locked, receive: receive)
        observe(distributed, name: .init("com.apple.screenIsUnlocked"), event: .unlocked, receive: receive)
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, PresenceSystemEvent)] = [
            (NSWorkspace.screensDidSleepNotification, .screensSlept),
            (NSWorkspace.screensDidWakeNotification, .screensWoke),
            (NSWorkspace.willSleepNotification, .willSleep),
            (NSWorkspace.didWakeNotification, .didWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionResigned),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionBecameActive)
        ]
        for (name, event) in events { observe(workspace, name: name, event: event, receive: receive) }
    }

    func stop() {
        for (center, token) in observations { center.removeObserver(token) }
        observations.removeAll()
    }

    isolated deinit {
        for (center, token) in observations { center.removeObserver(token) }
    }

    private func observe(_ center: NotificationCenter, name: Notification.Name,
                         event: PresenceSystemEvent,
                         receive: @escaping @MainActor (PresenceSystemEvent) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { receive(event) }
        }
        observations.append((center, token))
    }

    private static func screenAwake() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsAsleep($0) == 0 }
    }
}
