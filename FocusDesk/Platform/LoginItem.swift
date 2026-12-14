/**
 * [INPUT]: 依赖 L10n、ServiceManagement 的 SMAppService.mainApp；错误统一为 FocusDeskError。
 * [OUTPUT]: 提供 LoginItemStatus、LoginItemService 协议、SystemLoginItem 与可观察的 LoginItemSetting。
 * [POS]: Platform 的登录项薄封装。系统状态是唯一事实来源，应用不在 SQLite 或 UserDefaults 另存开关。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Observation
import ServiceManagement

enum LoginItemStatus: Equatable, Sendable {
    case enabled
    case disabled
    /// 已注册，等待用户在系统设置中允许。
    case requiresApproval
    /// 系统报告找不到该登录项。仍允许尝试开启，以注册结果为准。
    case notFound
}

@MainActor
protocol LoginItemService: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

/// 登录项的界面状态；每次读取都回到系统，开关不停留在请求值。
@Observable @MainActor
final class LoginItemSetting {
    /// 应用只有一个登录项；共享实例只在首次使用时读取系统。
    static let shared = LoginItemSetting(service: SystemLoginItem())

    private(set) var status: LoginItemStatus
    @ObservationIgnored private let service: any LoginItemService

    init(service: any LoginItemService) {
        self.service = service
        status = service.status
    }

    /// 等待批准时登记已存在；关闭开关即撤销登记。
    var isOn: Bool { status == .enabled || status == .requiresApproval }

    func refresh() { status = service.status }

    func setEnabled(_ enabled: Bool) throws {
        defer { refresh() }
        guard enabled != isOn else { return }
        if enabled { try service.register() } else { try service.unregister() }
    }

    func openSystemSettings() { service.openSystemSettings() }
}

extension LoginItemStatus {
    init(_ status: SMAppService.Status) {
        switch status {
        case .enabled: self = .enabled
        case .notRegistered: self = .disabled
        case .requiresApproval: self = .requiresApproval
        case .notFound: self = .notFound
        @unknown default: self = .notFound
        }
    }
}

@MainActor
final class SystemLoginItem: LoginItemService {
    var status: LoginItemStatus { LoginItemStatus(SMAppService.mainApp.status) }

    func register() throws {
        do { try SMAppService.mainApp.register() }
        catch { if let failure = Self.failure(for: error, settled: kSMErrorAlreadyRegistered, action: L10n.text("开启", "enable")) { throw failure } }
    }

    func unregister() throws {
        do { try SMAppService.mainApp.unregister() }
        catch { if let failure = Self.failure(for: error, settled: kSMErrorJobNotFound, action: L10n.text("关闭", "disable")) { throw failure } }
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// 目标状态已经成立的错误码返回 nil，不打扰用户；其余转为统一错误。
    nonisolated static func failure(for error: Error, settled: Int, action: String) -> FocusDeskError? {
        let code = (error as NSError).code
        switch code {
        case settled: return nil
        case kSMErrorInvalidSignature: return .invalid(L10n.text("应用签名无效，系统拒绝\(action)登录项。", "The app signature is invalid. macOS can’t \(action) the login item."))
        case kSMErrorLaunchDeniedByUser: return .invalid(L10n.text("登录项已在系统设置中被拒绝。", "Login was denied in System Settings."))
        default: return .invalid(L10n.text("系统未能\(action)登录项（错误代码 \(code)）。", "macOS couldn’t \(action) the login item (error \(code))."))
        }
    }
}
