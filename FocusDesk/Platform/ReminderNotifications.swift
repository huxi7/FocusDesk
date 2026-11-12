/**
 * [INPUT]: 依赖 ReminderContract、FocusDeskError 与可注入的 UserNotifications 通道。
 * [OUTPUT]: 提供通知通道、代理桥、动作回调与按 ID 回报的投递失败。
 * [POS]: Platform 按版本串行提交；撤回和替换使迟到失败失效，重试由应用协调器调度。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import OSLog
import UserNotifications

// MARK: - 通知中心边界

@MainActor
protocol ReminderNotificationCenter: AnyObject {
    var delegate: (any UNUserNotificationCenterDelegate)? { get set }
    func authorizationStatus() async throws -> UNAuthorizationStatus
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>)
    func add(_ request: UNNotificationRequest) async throws
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
}

/// 仅在真正的应用装配中创建；测试显式注入假中心。
@MainActor
final class SystemReminderNotificationCenter: ReminderNotificationCenter {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter) { self.center = center }
    convenience init() { self.init(center: .current()) }

    var delegate: (any UNUserNotificationCenterDelegate)? {
        get { center.delegate }
        set { center.delegate = newValue }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        try await center.requestAuthorization(options: options)
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        center.setNotificationCategories(categories)
    }

    func add(_ request: UNNotificationRequest) async throws { try await center.add(request) }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}

// MARK: - 动作与跨隔离区数据

enum ReminderNotificationButton: String, CaseIterable, Sendable {
    case resume, end, start, snooze, writeNextFirstTask

    var title: String {
        switch self {
        case .resume: "继续"
        case .end: "结束"
        case .start: "开始"
        case .snooze: "稍后"
        case .writeNextFirstTask: "写下明天第一件事"
        }
    }

    static func candidates(for kind: ReminderKind) -> [Self] {
        switch kind {
        case .pause: [.resume, .end]
        case .start: [.start, .snooze]
        case .wrapUp: [.writeNextFirstTask]
        }
    }

    func action(startTitle: String?) -> ReminderAction? {
        switch self {
        case .resume: .resume
        case .end: .end
        case .snooze: .snooze
        case .writeNextFirstTask: .writeNextFirstTask
        case .start:
            if let startTitle, !startTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                .start(title: startTitle)
            } else { nil }
        }
    }
}

/// 代理只跨线程转送已解析的值，不转送可变 userInfo 或 SDK 响应对象。
struct ReminderNotificationPayload: Sendable {
    static let revisionKey = "focusdesk.revision"
    static let startTitleKey = "focusdesk.startTitle"

    let id: UUID?
    let revision: UUID?
    let category: String
    let startTitle: String?

    init(request: UNNotificationRequest) {
        id = UUID(uuidString: request.identifier)
        revision = (request.content.userInfo[Self.revisionKey] as? String).flatMap(UUID.init(uuidString:))
        category = request.content.categoryIdentifier
        startTitle = request.content.userInfo[Self.startTitleKey] as? String
    }
}

/// SDK 回调可来自任意队列。所有分支经同一桥调用一次 completion。
final class ReminderNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    private let onResponse: @MainActor @Sendable (ReminderNotificationPayload, String) -> Void
    private let shouldPresent: @MainActor @Sendable (ReminderNotificationPayload) -> Bool

    init(onResponse: @escaping @MainActor @Sendable (ReminderNotificationPayload, String) -> Void,
         shouldPresent: @escaping @MainActor @Sendable (ReminderNotificationPayload) -> Bool) {
        self.onResponse = onResponse
        self.shouldPresent = shouldPresent
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        respond(to: ReminderNotificationPayload(request: response.notification.request),
                actionIdentifier: response.actionIdentifier, completionHandler: completionHandler)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        present(ReminderNotificationPayload(request: notification.request), completionHandler: completionHandler)
    }

    func respond(to payload: ReminderNotificationPayload, actionIdentifier: String,
                 completionHandler: @escaping @Sendable () -> Void) {
        Task { @MainActor in
            defer { completionHandler() }
            onResponse(payload, actionIdentifier)
        }
    }

    func present(_ payload: ReminderNotificationPayload,
                 completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor in
            completionHandler(shouldPresent(payload) ? [.banner, .sound] : [])
        }
    }
}

// MARK: - 通知生命周期

@MainActor
final class ReminderNotifications: ReminderNotifying {
    private struct Entry {
        let prompt: ReminderPrompt
        let revision = UUID()

        var startTitle: String? {
            prompt.actions.compactMap { action -> String? in
                guard case let .start(title) = action,
                      !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return title
            }.first
        }

        var buttons: [ReminderNotificationButton] {
            ReminderNotificationButton.candidates(for: prompt.kind).filter { button in
                guard let action = button.action(startTitle: startTitle) else { return false }
                return prompt.actions.contains(action)
            }
        }

        var category: String { ReminderNotifications.categoryID(kind: prompt.kind, buttons: buttons) }

        var request: UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.title = prompt.title
            content.body = prompt.detail
            content.sound = .default
            content.categoryIdentifier = category
            content.userInfo = [ReminderNotificationPayload.revisionKey: revision.uuidString]
            if buttons.contains(.start), let startTitle {
                content.userInfo[ReminderNotificationPayload.startTitleKey] = startTitle
            }
            return UNNotificationRequest(identifier: prompt.id.uuidString, content: content, trigger: nil)
        }
    }

    var onAction: ((UUID, ReminderAction) -> Void)?
    var onDeliveryFailure: ((UUID) -> Void)?
    private(set) var lastError: FocusDeskError?
    private var authorization: UNAuthorizationStatus = .notDetermined
    private var authorizationFailed = false
    private var authorizationRevision = UUID()
    private var authorizationRequest: Task<Result<Bool, Error>, Never>?
    private let center: any ReminderNotificationCenter
    private var bridge: ReminderNotificationDelegate?
    private var entries: [UUID: Entry] = [:]
    private var pending: [UUID: Entry] = [:]
    private var worker: Task<Void, Never>?
    private let logger = Logger(subsystem: "local.focusdesk.app", category: "ReminderNotifications")

    var isAvailable: Bool {
        guard !authorizationFailed else { return false }
        switch authorization {
        case .notDetermined, .authorized, .provisional: return true
        case .denied: return false
        @unknown default: return false
        }
    }

    /// 启动和应用激活时调用 refreshAuthorization；构造阶段不请求授权。
    init(center: any ReminderNotificationCenter) {
        self.center = center
        bridge = ReminderNotificationDelegate(
            onResponse: { [weak self] payload, action in self?.receive(payload, actionIdentifier: action) },
            shouldPresent: { [weak self] payload in self?.matchingEntry(payload) != nil }
        )
        center.delegate = bridge
        center.setNotificationCategories(Self.categories())
    }

    func refreshAuthorization() async {
        do { try await readAuthorization() }
        catch {
            authorizationFailed = true
            recordFailure("系统未能读取通知授权状态。")
        }
    }

    private func readAuthorization() async throws {
        if let request = authorizationRequest { _ = await request.value }
        let revision = UUID()
        authorizationRevision = revision
        do {
            let status = try await center.authorizationStatus()
            guard authorizationRevision == revision else { return }
            authorization = status
            authorizationFailed = false
        } catch {
            guard authorizationRevision == revision else { return }
            throw error
        }
    }

    func deliver(_ prompt: ReminderPrompt) {
        let entry = Entry(prompt: prompt)
        entries[prompt.id] = entry
        pending[prompt.id] = entry
        guard worker == nil else { return }
        worker = Task { [weak self] in await self?.drain() }
    }

    func withdraw(_ id: UUID) {
        entries[id] = nil
        pending[id] = nil
        removeFromCenter(id)
    }

    /// 等待本地提交队列结束；系统接受请求不代表横幅已展示。
    func waitUntilIdle() async { await worker?.value }

    private func drain() async {
        defer { worker = nil }
        while let (id, entry) = pending.first {
            pending[id] = nil
            let allowed = await authorizeIfNeeded(for: entry)
            guard entries[id]?.revision == entry.revision else { continue }
            guard allowed else {
                entries[id] = nil
                removeFromCenter(id)
                continue
            }
            removeFromCenter(id)
            do {
                try await center.add(entry.request)
                // 单一提交循环保证这里不会删掉已提交的新版本。
                if entries[id]?.revision != entry.revision { removeFromCenter(id) }
            } catch {
                removeFromCenter(id)
                reportDeliveryFailure(entry, message: "系统未能提交提醒通知。")
            }
        }
    }

    private func authorizeIfNeeded(for entry: Entry) async -> Bool {
        do { try await readAuthorization() }
        catch {
            authorizationFailed = true
            reportDeliveryFailure(entry, message: "系统未能读取通知授权状态。")
            return false
        }
        guard entries[entry.prompt.id]?.revision == entry.revision else { return false }
        guard isAvailable else { return false }
        guard authorization == .notDetermined else { return true }
        authorizationRevision = UUID()
        let request = Task { @MainActor [center] in
            do { return Result<Bool, Error>.success(try await center.requestAuthorization(options: [.alert, .sound])) }
            catch { return .failure(error) }
        }
        authorizationRequest = request
        let result = await request.value
        authorizationRequest = nil
        authorizationRevision = UUID()
        switch result {
        case let .success(granted):
            authorization = granted ? .authorized : .denied
            authorizationFailed = false
            return granted
        case .failure:
            authorizationFailed = true
            reportDeliveryFailure(entry, message: "系统未能读取通知授权结果。")
            return false
        }
    }

    private func reportDeliveryFailure(_ entry: Entry, message: String) {
        let id = entry.prompt.id
        guard entries[id]?.revision == entry.revision else { return }
        withdraw(id)
        recordFailure(message)
        onDeliveryFailure?(id)
    }

    private func removeFromCenter(_ id: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    private func matchingEntry(_ payload: ReminderNotificationPayload) -> Entry? {
        guard let id = payload.id, let revision = payload.revision,
              let entry = entries[id], entry.revision == revision,
              entry.category == payload.category else { return nil }
        return entry
    }

    private func receive(_ payload: ReminderNotificationPayload, actionIdentifier: String) {
        guard let entry = matchingEntry(payload) else { return }
        let action: ReminderAction
        switch actionIdentifier {
        case UNNotificationDefaultActionIdentifier: action = .open
        case UNNotificationDismissActionIdentifier: action = .dismiss
        default:
            guard let button = ReminderNotificationButton(rawValue: actionIdentifier),
                  entry.buttons.contains(button),
                  let resolved = button.action(startTitle: payload.startTitle),
                  entry.prompt.actions.contains(resolved) else { return }
            if button == .start, payload.startTitle != entry.startTitle { return }
            action = resolved
        }
        withdraw(entry.prompt.id)
        onAction?(entry.prompt.id, action)
    }

    private func recordFailure(_ message: String) {
        lastError = .invalid(message)
        // 不记录错误描述；系统错误描述可包含请求正文。
        logger.error("系统通知操作失败。")
    }

    nonisolated private static func categoryID(kind: ReminderKind, buttons: [ReminderNotificationButton]) -> String {
        (["focusdesk", kind.rawValue] + buttons.map(\.rawValue)).joined(separator: ".")
    }

    private static func categories() -> Set<UNNotificationCategory> {
        var result = Set<UNNotificationCategory>()
        for kind in [ReminderKind.pause, .start, .wrapUp] {
            let candidates = ReminderNotificationButton.candidates(for: kind)
            // 预注册有限动作子集；缺少标题的开工提醒只显示其实际允许的动作。
            for mask in 0..<(1 << candidates.count) {
                let buttons = candidates.enumerated().compactMap { index, button in
                    mask & (1 << index) == 0 ? nil : button
                }
                let actions = buttons.map { button in
                    UNNotificationAction(identifier: button.rawValue, title: button.title, options: [.foreground])
                }
                result.insert(UNNotificationCategory(identifier: categoryID(kind: kind, buttons: buttons),
                                                     actions: actions, intentIdentifiers: [], options: [.customDismissAction]))
            }
        }
        return result
    }
}
