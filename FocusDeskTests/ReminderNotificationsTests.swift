/**
 * [INPUT]: 依赖 ReminderNotifications 与本文件的假通知中心、可控异步授权和提交。
 * [OUTPUT]: 验证授权、版本替换、撤回、动作校验及按版本有效的投递失败回调。
 * [POS]: 通知服务的隔离验收。仅创建通知值对象，不调用系统通知中心或真实权限请求。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Synchronization
import Testing
import UserNotifications
@testable import FocusDesk

@Suite("提醒通知平台服务")
@MainActor
struct ReminderNotificationsTests {
    @Test("构造和回读不申请权限，首个送达才申请横幅与声音")
    func firstAuthorization() async throws {
        let center = FakeReminderNotificationCenter()
        let service = ReminderNotifications(center: center)
        #expect(service.isAvailable)
        await service.refreshAuthorization()
        #expect(service.isAvailable)
        #expect(center.authorizationCalls == 0)
        #expect(center.requests.isEmpty)
        let prompt = notificationPrompt()
        service.deliver(prompt)
        await service.waitUntilIdle()
        #expect(center.authorizationCalls == 1)
        #expect(center.requestedOptions == [.alert, .sound])
        let request = try #require(center.delivered[prompt.id.uuidString])
        #expect(request.identifier == prompt.id.uuidString)
        #expect(request.content.title == prompt.title)
        #expect(request.content.body == prompt.detail)
        #expect(request.content.sound != nil)
        #expect(request.trigger == nil)
        service.deliver(notificationPrompt())
        await service.waitUntilIdle()
        #expect(center.authorizationCalls == 1)
        #expect(service.lastError == nil)
    }

    @Test("拒绝后跳过通知，用户在设置中允许后恢复")
    func denialAndRefresh() async {
        let center = FakeReminderNotificationCenter()
        center.grantsAuthorization = false
        let service = ReminderNotifications(center: center)
        var failures: [UUID] = []
        service.onDeliveryFailure = { failures.append($0) }
        service.deliver(notificationPrompt())
        await service.waitUntilIdle()
        #expect(!service.isAvailable)
        #expect(center.requests.isEmpty)
        service.deliver(notificationPrompt())
        await service.waitUntilIdle()
        #expect(center.authorizationCalls == 1)
        center.status = .authorized
        await service.refreshAuthorization()
        #expect(service.isAvailable)
        #expect(center.requests.isEmpty, "授权恢复不重发已放弃的提醒")
        service.deliver(notificationPrompt())
        await service.waitUntilIdle()
        #expect(center.requests.count == 1)
        center.status = .denied
        await service.refreshAuthorization()
        #expect(!service.isAvailable)
        #expect(failures.isEmpty)
    }

    @Test("已有授权状态按系统回读，不重复请求", arguments: [UNAuthorizationStatus.authorized, .provisional, .denied])
    func existingAuthorization(_ status: UNAuthorizationStatus) async {
        let center = FakeReminderNotificationCenter(status: status)
        let service = ReminderNotifications(center: center)
        await service.refreshAuthorization()
        #expect(service.isAvailable == (status != .denied))
        service.deliver(notificationPrompt())
        await service.waitUntilIdle()
        #expect(center.authorizationCalls == 0)
        #expect(center.requests.count == (status == .denied ? 0 : 1))
    }

    @Test("等待授权时撤回，授权通过后不复活")
    func withdrawDuringAuthorization() async {
        let center = FakeReminderNotificationCenter()
        center.holdsAuthorization = true
        let service = ReminderNotifications(center: center)
        let prompt = notificationPrompt()
        service.deliver(prompt)
        await center.authorizationBegan()
        service.withdraw(prompt.id)
        #expect(center.removedPending.contains(prompt.id.uuidString))
        #expect(center.removedDelivered.contains(prompt.id.uuidString))
        center.completeAuthorization()
        await service.waitUntilIdle()
        #expect(center.requests.isEmpty)
        #expect(service.isAvailable)
    }

    @Test("排队前撤回不触发权限请求")
    func withdrawBeforeWorkerRuns() async {
        let center = FakeReminderNotificationCenter()
        let service = ReminderNotifications(center: center)
        let prompt = notificationPrompt()
        service.deliver(prompt)
        service.withdraw(prompt.id)
        await service.waitUntilIdle()
        #expect(center.authorizationCalls == 0)
        #expect(center.requests.isEmpty)
    }

    @Test("查询授权状态期间撤回，不再打开授权请求")
    func withdrawDuringSettingsRead() async {
        let center = FakeReminderNotificationCenter()
        center.holdsSettings = true
        let service = ReminderNotifications(center: center)
        let prompt = notificationPrompt()
        service.deliver(prompt)
        await center.settingsBegan()
        service.withdraw(prompt.id)
        center.completeSettings()
        await service.waitUntilIdle()
        #expect(center.authorizationCalls == 0)
        #expect(center.requests.isEmpty)
    }

    @Test("重叠授权回读只采纳最后发起的查询")
    func overlappingAuthorizationRefresh() async {
        let center = FakeReminderNotificationCenter(status: .denied)
        center.holdsSettings = true
        let service = ReminderNotifications(center: center)
        let stale = Task { await service.refreshAuthorization() }
        await center.settingsBegan()
        center.holdsSettings = false
        center.status = .authorized
        await service.refreshAuthorization()
        center.completeSettings()
        await stale.value
        #expect(service.isAvailable)
        #expect(center.authorizationCalls == 0)
    }

    @Test("同一 ID 在授权等待中更新，只提交最后内容")
    func replacementDuringAuthorization() async throws {
        let center = FakeReminderNotificationCenter()
        center.holdsAuthorization = true
        let service = ReminderNotifications(center: center)
        var prompt = notificationPrompt()
        service.deliver(prompt)
        await center.authorizationBegan()
        prompt.title = "已暂停 25 分钟"
        prompt.detail = "第 3 次提醒"
        service.deliver(prompt)
        center.completeAuthorization()
        await service.waitUntilIdle()
        #expect(center.requests.count == 1)
        #expect(try #require(center.delivered[prompt.id.uuidString]).content.title == prompt.title)
        #expect(center.authorizationCalls == 1)
    }

    @Test("在系统提交等待中撤回，提交完成后再次清除")
    func withdrawDuringAdd() async {
        let center = FakeReminderNotificationCenter(status: .authorized)
        center.holdsAdd = true
        let service = ReminderNotifications(center: center)
        let prompt = notificationPrompt()
        service.deliver(prompt)
        await center.addBegan()
        service.withdraw(prompt.id)
        let removals = center.removedDelivered.count
        center.completeAdd()
        await service.waitUntilIdle()
        #expect(center.delivered.isEmpty)
        #expect(center.removedDelivered.count > removals)
        #expect(center.removedPending.last == prompt.id.uuidString)
    }

    @Test("系统提交中的同 ID 替换串行完成，旧回调失效")
    func replacementDuringAdd() async throws {
        let center = FakeReminderNotificationCenter(status: .authorized)
        center.holdsAdd = true
        let service = ReminderNotifications(center: center)
        var prompt = notificationPrompt()
        service.deliver(prompt)
        await center.addBegan()
        let old = try #require(center.requests.first)
        prompt.title = "新版提醒"
        service.deliver(prompt)
        center.completeAdd()
        await service.waitUntilIdle()
        let latest = try #require(center.delivered[prompt.id.uuidString])
        #expect(center.requests.count == 2)
        #expect(latest.content.title == "新版提醒")
        #expect(center.maximumConcurrentAdds == 1)
        var actions: [ReminderAction] = []
        service.onAction = { _, action in actions.append(action) }
        try await respond(center, request: old, action: "resume")
        #expect(actions.isEmpty)
        #expect(try await present(center, request: old).isEmpty)
        try await respond(center, request: latest, action: "resume")
        #expect(actions == [.resume])
    }

    @Test("分类只展示允许的动作，空标题没有开始按钮")
    func categoriesRespectActions() async throws {
        let center = FakeReminderNotificationCenter(status: .authorized)
        let service = ReminderNotifications(center: center)
        let cases: [(ReminderKind, [ReminderAction], [String])] = [
            (.pause, [.resume, .end], ["继续", "结束"]),
            (.pause, [.end], ["结束"]),
            (.start, [.start(title: "阅读"), .snooze], ["开始", "稍后"]),
            (.start, [.start(title: " \n "), .snooze], ["稍后"]),
            (.start, [.snooze], ["稍后"]),
            (.start, [], []),
            (.wrapUp, [.writeNextFirstTask], ["写下明天第一件事"]),
            (.wrapUp, [.saveNextFirstTask(title: "阅读"), .resume], [])
        ]
        for (kind, actions, titles) in cases {
            let prompt = notificationPrompt(kind: kind, actions: actions)
            service.deliver(prompt)
            await service.waitUntilIdle()
            let request = try #require(center.delivered[prompt.id.uuidString])
            let category = try #require(center.categories.first { $0.identifier == request.content.categoryIdentifier })
            #expect(category.actions.map(\.title) == titles)
            #expect(category.options.contains(.customDismissAction))
            if !titles.contains("开始") {
                #expect(request.content.userInfo[ReminderNotificationPayload.startTitleKey] == nil)
            }
        }
    }

    @Test("按钮、点击主体和清除映射为契约动作")
    func actionMapping() async throws {
        let center = FakeReminderNotificationCenter(status: .authorized)
        let service = ReminderNotifications(center: center)
        let cases: [(ReminderKind, String, ReminderAction)] = [
            (.pause, "resume", .resume), (.pause, "end", .end),
            (.start, "start", .start(title: "阅读：第一章")), (.start, "snooze", .snooze),
            (.wrapUp, "writeNextFirstTask", .writeNextFirstTask),
            (.pause, UNNotificationDefaultActionIdentifier, .open),
            (.pause, UNNotificationDismissActionIdentifier, .dismiss)
        ]
        for (kind, identifier, expected) in cases {
            let prompt = notificationPrompt(kind: kind, actions: [expected])
            service.deliver(prompt)
            await service.waitUntilIdle()
            let request = try #require(center.delivered[prompt.id.uuidString])
            var received: [(UUID, ReminderAction)] = []
            service.onAction = { received.append(($0, $1)) }
            try await respond(center, request: request, action: identifier)
            #expect(received.count == 1)
            #expect(received.first?.0 == prompt.id)
            #expect(received.first?.1 == expected)
            try await respond(center, request: request, action: identifier)
            #expect(received.count == 1, "一个提醒版本只消费一次")
        }
    }

    @Test("标题必须来自当前提醒，错类型、篡改、未知动作与过期 ID 被忽略")
    func invalidResponses() async throws {
        let center = FakeReminderNotificationCenter(status: .authorized)
        let service = ReminderNotifications(center: center)
        let title = "阅读：第一章"
        let prompt = notificationPrompt(kind: .start, actions: [.start(title: title), .snooze])
        service.deliver(prompt)
        await service.waitUntilIdle()
        let request = try #require(center.delivered[prompt.id.uuidString])
        #expect(request.content.userInfo[ReminderNotificationPayload.startTitleKey] as? String == title)
        var received: [ReminderAction] = []
        service.onAction = { _, action in received.append(action) }
        for value: Any in [42, "", "另一个标题"] {
            let changed = changedRequest(request) { $0.userInfo[ReminderNotificationPayload.startTitleKey] = value }
            try await respond(center, request: changed, action: "start")
        }
        try await respond(center, request: request, action: "resume")
        try await respond(center, request: request, action: "unknown")
        let malformed = changedRequest(request) { $0.userInfo[ReminderNotificationPayload.revisionKey] = 42 }
        try await respond(center, request: malformed, action: UNNotificationDefaultActionIdentifier)
        let unknown = UNNotificationRequest(identifier: UUID().uuidString, content: request.content, trigger: nil)
        try await respond(center, request: unknown, action: "start")
        let badID = UNNotificationRequest(identifier: "not-a-uuid", content: request.content, trigger: nil)
        try await respond(center, request: badID, action: "start")
        let wrongCategory = changedRequest(request) { $0.categoryIdentifier = "focusdesk.pause" }
        try await respond(center, request: wrongCategory, action: "start")
        #expect(received.isEmpty)
        service.withdraw(prompt.id)
        try await respond(center, request: request, action: "snooze")
        #expect(received.isEmpty)
    }

    @Test("前台呈现横幅和声音，撤回与服务释放后仍完成代理回调")
    func foregroundAndReleasedOwner() async throws {
        let center = FakeReminderNotificationCenter(status: .authorized)
        var service: ReminderNotifications? = ReminderNotifications(center: center)
        let prompt = notificationPrompt()
        service?.deliver(prompt)
        await service?.waitUntilIdle()
        let request = try #require(center.delivered[prompt.id.uuidString])
        #expect(try await present(center, request: request) == [.banner, .sound])
        service?.withdraw(prompt.id)
        #expect(try await present(center, request: request).isEmpty)
        let bridge = try #require(center.delegate as? ReminderNotificationDelegate)
        weak let weakService = service
        service = nil
        #expect(weakService == nil)
        #expect(await presentation(bridge, request: request).isEmpty)
        await response(bridge, request: request, action: UNNotificationDefaultActionIdentifier)
    }

    @Test("授权与提交失败可观察，失败提醒不接受动作")
    func failuresAreVisible() async throws {
        let center = FakeReminderNotificationCenter()
        center.authorizationError = true
        let service = ReminderNotifications(center: center)
        service.deliver(notificationPrompt())
        await service.waitUntilIdle()
        #expect(!service.isAvailable)
        #expect(service.lastError != nil)
        #expect(center.requests.isEmpty)
        center.status = .authorized
        await service.refreshAuthorization()
        #expect(service.isAvailable)
        center.addError = true
        service.deliver(notificationPrompt())
        await service.waitUntilIdle()
        #expect(service.lastError == .invalid("系统未能提交提醒通知。"))
        #expect(center.delivered.isEmpty)
        var received: [ReminderAction] = []
        service.onAction = { _, action in received.append(action) }
        try await respond(center, request: #require(center.requests.first), action: "resume")
        #expect(received.isEmpty)
    }

    @Test("查询、申请和提交失败各回报一次 ID，只有显式重投才重试",
          arguments: ["settings", "authorization", "submission"])
    func deliveryFailureCallback(_ stage: String) async throws {
        let center = failureCenter(stage: stage)
        let service = ReminderNotifications(center: center)
        let prompt = notificationPrompt()
        var failures: [UUID] = []
        service.onDeliveryFailure = { failures.append($0) }
        service.deliver(prompt)
        await service.waitUntilIdle()
        #expect(failures == [prompt.id])
        #expect(service.lastError != nil)
        #expect(center.delivered.isEmpty)
        #expect(center.requests.count == (stage == "submission" ? 1 : 0))
        #expect(center.authorizationCalls == (stage == "authorization" ? 1 : 0))

        center.settingsError = false
        center.authorizationError = false
        center.addError = false
        center.status = .authorized
        service.deliver(prompt)
        await service.waitUntilIdle()
        #expect(failures == [prompt.id])
        #expect(try #require(center.delivered[prompt.id.uuidString]).content.title == prompt.title)
    }

    @Test("撤回使查询、申请和提交的迟到失败失效",
          arguments: ["settings", "authorization", "submission"])
    func withdrawnFailureCallback(_ stage: String) async {
        let center = failureCenter(stage: stage, delayed: true)
        let service = ReminderNotifications(center: center)
        let prompt = notificationPrompt()
        var failures: [UUID] = []
        service.onDeliveryFailure = { failures.append($0) }
        service.deliver(prompt)
        switch stage {
        case "settings": await center.settingsBegan()
        case "authorization": await center.authorizationBegan()
        default: await center.addBegan()
        }
        service.withdraw(prompt.id)
        center.completeSettings()
        center.completeAuthorization()
        center.completeAdd()
        await service.waitUntilIdle()
        #expect(failures.isEmpty)
        #expect(service.lastError == nil)
        #expect(center.delivered.isEmpty)
    }

    @Test("同 ID 替换后只回报新版本失败，旧版本迟到失败不回报",
          arguments: ["settings", "authorization", "submission"])
    func replacedFailureCallback(_ stage: String) async {
        let center = failureCenter(stage: stage, delayed: true)
        let service = ReminderNotifications(center: center)
        var prompt = notificationPrompt()
        var failures: [UUID] = []
        service.onDeliveryFailure = { failures.append($0) }
        service.deliver(prompt)
        switch stage {
        case "settings": await center.settingsBegan()
        case "authorization": await center.authorizationBegan()
        default: await center.addBegan()
        }
        prompt.title = "新版本提醒"
        service.deliver(prompt)
        center.completeSettings()
        center.completeAuthorization()
        center.completeAdd()
        await service.waitUntilIdle()
        #expect(failures == [prompt.id])
        #expect(center.delivered.isEmpty)
    }

    @Test("独立授权回读失败保留错误，不虚构投递 ID")
    func standaloneSettingsFailure() async {
        let center = failureCenter(stage: "settings")
        let service = ReminderNotifications(center: center)
        var failures: [UUID] = []
        service.onDeliveryFailure = { failures.append($0) }
        await service.refreshAuthorization()
        #expect(failures.isEmpty)
        #expect(!service.isAvailable)
        #expect(service.lastError == .invalid("系统未能读取通知授权状态。"))
    }
}

// MARK: - 假通知中心

@MainActor
private final class FakeReminderNotificationCenter: ReminderNotificationCenter {
    weak var delegate: (any UNUserNotificationCenterDelegate)?
    var status: UNAuthorizationStatus
    var categories = Set<UNNotificationCategory>()
    var requestedOptions: UNAuthorizationOptions = []
    var authorizationCalls = 0
    var grantsAuthorization = true
    var holdsAuthorization = false
    var holdsSettings = false
    var settingsError = false
    var authorizationError = false
    var holdsAdd = false
    var addError = false
    var requests: [UNNotificationRequest] = []
    var delivered: [String: UNNotificationRequest] = [:]
    var removedPending: [String] = []
    var removedDelivered: [String] = []
    var maximumConcurrentAdds = 0
    private var activeAdds = 0
    private var authorizationGate: CheckedContinuation<Void, Never>?
    private var settingsCalls = 0
    private var settingsGate: CheckedContinuation<Void, Never>?
    private var settingsWaiter: CheckedContinuation<Void, Never>?
    private var addGate: CheckedContinuation<Void, Never>?
    private var authorizationWaiter: CheckedContinuation<Void, Never>?
    private var addWaiter: CheckedContinuation<Void, Never>?

    init(status: UNAuthorizationStatus = .notDetermined) { self.status = status }
    func authorizationStatus() async throws -> UNAuthorizationStatus {
        settingsCalls += 1
        let snapshot = status
        settingsWaiter?.resume()
        settingsWaiter = nil
        if holdsSettings { await withCheckedContinuation { settingsGate = $0 } }
        if settingsError { throw FocusDeskError.invalid("假授权查询失败") }
        return snapshot
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        authorizationCalls += 1
        requestedOptions = options
        authorizationWaiter?.resume()
        authorizationWaiter = nil
        if holdsAuthorization { await withCheckedContinuation { authorizationGate = $0 } }
        if authorizationError { throw FocusDeskError.invalid("假授权失败") }
        status = grantsAuthorization ? .authorized : .denied
        return grantsAuthorization
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) { self.categories = categories }

    func add(_ request: UNNotificationRequest) async throws {
        requests.append(request)
        activeAdds += 1
        maximumConcurrentAdds = max(maximumConcurrentAdds, activeAdds)
        defer { activeAdds -= 1 }
        addWaiter?.resume()
        addWaiter = nil
        if holdsAdd { await withCheckedContinuation { addGate = $0 } }
        if addError { throw FocusDeskError.invalid("假提交失败") }
        delivered[request.identifier] = request
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) { removedPending += identifiers }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        removedDelivered += identifiers
        for id in identifiers { delivered[id] = nil }
    }

    func authorizationBegan() async {
        if authorizationCalls > 0 { return }
        await withCheckedContinuation { authorizationWaiter = $0 }
    }

    func settingsBegan() async {
        if settingsCalls > 0 { return }
        await withCheckedContinuation { settingsWaiter = $0 }
    }

    func completeSettings() {
        holdsSettings = false
        settingsGate?.resume()
        settingsGate = nil
    }

    func addBegan() async {
        if !requests.isEmpty { return }
        await withCheckedContinuation { addWaiter = $0 }
    }

    func completeAuthorization() {
        holdsAuthorization = false
        authorizationGate?.resume()
        authorizationGate = nil
    }

    func completeAdd() {
        holdsAdd = false
        addGate?.resume()
        addGate = nil
    }
}

// MARK: - 代理验收辅助

@MainActor
private func failureCenter(stage: String, delayed: Bool = false) -> FakeReminderNotificationCenter {
    let center = FakeReminderNotificationCenter(status: stage == "submission" ? .authorized : .notDetermined)
    center.settingsError = stage == "settings"
    center.authorizationError = stage == "authorization"
    center.addError = stage == "submission"
    center.holdsSettings = delayed && stage == "settings"
    center.holdsAuthorization = delayed && stage == "authorization"
    center.holdsAdd = delayed && stage == "submission"
    return center
}

private func notificationPrompt(kind: ReminderKind = .pause, actions: [ReminderAction] = [.resume, .end]) -> ReminderPrompt {
    ReminderPrompt(id: UUID(), kind: kind, level: .notification,
                   title: "阅读已暂停 20 分钟", detail: "12:07 起 · 第 2 次提醒", actions: actions)
}

private func changedRequest(_ request: UNNotificationRequest, change: (UNMutableNotificationContent) -> Void) -> UNNotificationRequest {
    let content = request.content.mutableCopy() as! UNMutableNotificationContent
    change(content)
    return UNNotificationRequest(identifier: request.identifier, content: content, trigger: nil)
}

@MainActor
private func respond(_ center: FakeReminderNotificationCenter, request: UNNotificationRequest, action: String) async throws {
    let bridge = try #require(center.delegate as? ReminderNotificationDelegate)
    await response(bridge, request: request, action: action)
}

@MainActor
private func present(_ center: FakeReminderNotificationCenter, request: UNNotificationRequest) async throws -> UNNotificationPresentationOptions {
    let bridge = try #require(center.delegate as? ReminderNotificationDelegate)
    return await presentation(bridge, request: request)
}

@MainActor
private func response(_ bridge: ReminderNotificationDelegate, request: UNNotificationRequest, action: String) async {
    let calls = Mutex(0)
    let payload = ReminderNotificationPayload(request: request)
    await withCheckedContinuation { continuation in
        Task.detached {
            bridge.respond(to: payload, actionIdentifier: action) {
                calls.withLock { $0 += 1 }
                continuation.resume()
            }
        }
    }
    #expect(calls.withLock { $0 } == 1)
}

@MainActor
private func presentation(_ bridge: ReminderNotificationDelegate, request: UNNotificationRequest) async -> UNNotificationPresentationOptions {
    let calls = Mutex(0)
    let payload = ReminderNotificationPayload(request: request)
    let options = await withCheckedContinuation { continuation in
        Task.detached {
            bridge.present(payload) { options in
                calls.withLock { $0 += 1 }
                continuation.resume(returning: options)
            }
        }
    }
    #expect(calls.withLock { $0 } == 1)
    return options
}
