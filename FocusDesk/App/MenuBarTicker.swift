/**
 * [INPUT]: 依赖显式传入的控制器、在场契约、DayBoundary 与可追加截止时刻。
 * [OUTPUT]: 运行与暂停每秒更新显示时刻；空闲每分钟，空闲离场每五分钟。
 * [POS]: 唯一标签时钟；不写快照，不依赖窗口点击；唤醒时由生命周期重排。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@Observable @MainActor
final class MenuBarTicker {
    static let shared = MenuBarTicker()
    private(set) var now = Date()
    var additionalDeadline: Date?
    var presence = PresenceState.present
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private weak var controller: SessionController?
    @ObservationIgnored private var generation = UUID()

    func start(controller: SessionController) {
        self.controller = controller
        isRunning = true
        observeAndSchedule()
    }
    func stop() {
        isRunning = false
        generation = UUID()
        task?.cancel()
        task = nil
        controller = nil
    }

    private func observeAndSchedule() {
        guard isRunning, let controller else { return }
        task?.cancel()
        generation = UUID()
        let token = generation
        withObservationTracking {
            _ = controller.snapshot
            _ = additionalDeadline
            _ = presence
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.isRunning, self.generation == token else { return }
                self.observeAndSchedule()
            }
        }
        now = controller.now
        task = Task { @MainActor [weak self, weak controller] in
            while !Task.isCancelled {
                guard let controller else { return }
                let now = controller.now
                let boundary = DayBoundary(controller.snapshot)
                let cutoff = boundary.endOfDay(boundary.day(containing: now), minutes: controller.snapshot.endOfDayMinutes)
                let deadline = [cutoff, self?.additionalDeadline].compactMap { $0 }.filter { $0 > now }.min()
                let next = Self.nextRefreshDate(now: now, status: controller.currentSession?.status,
                                               boundary: boundary, additionalDeadline: deadline,
                                               presence: self?.presence ?? .present)
                let delay = max(0.1, next.timeIntervalSince(now))
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.now = controller.now
            }
        }
    }

    static func nextRefreshDate(now: Date, status: SessionStatus?, boundary: DayBoundary,
                                additionalDeadline: Date? = nil,
                                presence: PresenceState = .present) -> Date {
        let interval: TimeInterval = status == .running || status == .paused ? 1 : (presence == .away ? 300 : 60)
        let tick = Date(timeIntervalSince1970: (floor(now.timeIntervalSince1970 / interval) + 1) * interval)
        var next = min(tick, boundary.interval(containing: now).end)
        if let additionalDeadline, additionalDeadline > now { next = min(next, additionalDeadline) }
        return next
    }
}
