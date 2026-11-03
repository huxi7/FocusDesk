/**
 * [INPUT]: 依赖控制器状态、统计时区与 Observation。
 * [OUTPUT]: 提供菜单栏标签的独立显示时刻。
 * [POS]: 将刷新任务移出 MenuBarExtra 标签，防止布局重入。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Observation

@Observable @MainActor
final class MenuBarTicker {
    static let shared = MenuBarTicker()
    private(set) var now = Date()
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() { observeAndSchedule() }
    func stop() { task?.cancel() }

    private func observeAndSchedule() {
        task?.cancel()
        let controller = withObservationTracking {
            let controller = AppServices.shared.controller
            _ = controller?.snapshot
            return controller
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeAndSchedule() }
        }
        guard let controller else { return }
        now = controller.now
        task = Task { @MainActor [weak self, weak controller] in
            while !Task.isCancelled {
                guard let controller else { return }
                let delay: TimeInterval
                if controller.currentSession?.status == .running {
                    delay = 1
                } else {
                    let zone = TimeZone(identifier: controller.snapshot.timeZoneIdentifier) ?? .current
                    let boundary = TimeMath.calendar(timeZone: zone).dateInterval(of: .day, for: controller.now)?.end
                    delay = max(1, (boundary?.timeIntervalSince(controller.now) ?? 60) + 0.1)
                }
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.now = controller.now
            }
        }
    }
}
