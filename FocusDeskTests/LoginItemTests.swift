/**
 * [INPUT]: 依赖 Platform 的 LoginItemSetting、系统状态映射和统一错误；注入假登录项，不调用系统注册。
 * [OUTPUT]: 向双语渲染测试提供 FakeLoginItem。验证状态映射、失败回读系统状态、需要批准时的动作与外部变化回读。
 * [POS]: 登录时打开的单元验收；真实注册由用户在开发版验证。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import ServiceManagement
import Testing
@testable import FocusDesk

@Suite("登录时打开")
@MainActor
struct LoginItemTests {
    @Test("系统状态映射为开关状态；未找到时仍可尝试开启")
    func statusMapping() throws {
        #expect(LoginItemStatus(SMAppService.Status.enabled) == .enabled)
        #expect(LoginItemStatus(SMAppService.Status.notRegistered) == .disabled)
        #expect(LoginItemStatus(SMAppService.Status.requiresApproval) == .requiresApproval)
        #expect(LoginItemStatus(SMAppService.Status.notFound) == .notFound)
        let expectations: [(LoginItemStatus, Bool)] = [(.enabled, true), (.requiresApproval, true), (.disabled, false), (.notFound, false)]
        for (status, isOn) in expectations {
            #expect(LoginItemSetting(service: FakeLoginItem(status: status)).isOn == isOn)
        }
        let service = FakeLoginItem(status: .notFound)
        let setting = LoginItemSetting(service: service)
        try setting.setEnabled(true)
        #expect(service.registerCalls == 1)
        #expect(setting.status == .enabled)
    }

    @Test("注册失败时开关回到系统真实状态，错误进入统一提示")
    func failedRegistrationRevertsToSystemState() throws {
        let rig = try TestRig()
        let service = FakeLoginItem(status: .disabled)
        service.failure = .invalid("系统未能开启登录项（错误代码 2）。")
        let setting = LoginItemSetting(service: service)
        #expect(!rig.controller.perform { try setting.setEnabled(true) })
        #expect(service.registerCalls == 1)
        #expect(setting.status == .disabled)
        #expect(!setting.isOn)
        #expect(rig.controller.errorMessage == "系统未能开启登录项（错误代码 2）。")
    }

    @Test("需要批准时保留登记，可打开系统设置或撤销")
    func approvalRequiredKeepsRegistration() throws {
        let service = FakeLoginItem(status: .disabled)
        service.statusAfterRegister = .requiresApproval
        let setting = LoginItemSetting(service: service)
        try setting.setEnabled(true)
        #expect(setting.status == .requiresApproval)
        #expect(setting.isOn)
        try setting.setEnabled(true)
        #expect(service.registerCalls == 1, "已登记时不重复注册")
        setting.openSystemSettings()
        #expect(service.openSettingsCalls == 1)
        try setting.setEnabled(false)
        #expect(service.unregisterCalls == 1)
        #expect(setting.status == .disabled)
    }

    @Test("系统设置中的改动在回读后呈现")
    func refreshReadsExternalChanges() {
        let service = FakeLoginItem(status: .enabled)
        let setting = LoginItemSetting(service: service)
        service.status = .disabled
        #expect(setting.status == .enabled, "未回读前保持上次读数")
        setting.refresh()
        #expect(setting.status == .disabled)
    }

    @Test("目标状态已成立的系统错误不打扰用户，其余转为中文事实")
    func systemErrorsMapToFacts() {
        func error(_ code: Int) -> NSError { NSError(domain: "SMAppServiceErrorDomain", code: code) }
        #expect(SystemLoginItem.failure(for: error(kSMErrorAlreadyRegistered), settled: kSMErrorAlreadyRegistered, action: "开启") == nil)
        #expect(SystemLoginItem.failure(for: error(kSMErrorJobNotFound), settled: kSMErrorJobNotFound, action: "关闭") == nil)
        #expect(SystemLoginItem.failure(for: error(kSMErrorInvalidSignature), settled: kSMErrorAlreadyRegistered, action: "开启")
            == .invalid("应用签名无效，系统拒绝开启登录项。"))
        #expect(SystemLoginItem.failure(for: error(kSMErrorLaunchDeniedByUser), settled: kSMErrorAlreadyRegistered, action: "开启")
            == .invalid("登录项已在系统设置中被拒绝。"))
        #expect(SystemLoginItem.failure(for: error(kSMErrorInternalFailure), settled: kSMErrorJobNotFound, action: "关闭")
            == .invalid("系统未能关闭登录项（错误代码 \(kSMErrorInternalFailure)）。"))
    }
}

@MainActor
final class FakeLoginItem: LoginItemService {
    var status: LoginItemStatus
    var statusAfterRegister: LoginItemStatus = .enabled
    var failure: FocusDeskError?
    private(set) var registerCalls = 0
    private(set) var unregisterCalls = 0
    private(set) var openSettingsCalls = 0

    init(status: LoginItemStatus) { self.status = status }

    func register() throws {
        registerCalls += 1
        if let failure { throw failure }
        status = statusAfterRegister
    }

    func unregister() throws {
        unregisterCalls += 1
        if let failure { throw failure }
        status = .disabled
    }

    func openSystemSettings() { openSettingsCalls += 1 }
}
