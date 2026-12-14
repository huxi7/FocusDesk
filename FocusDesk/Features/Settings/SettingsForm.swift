/**
 * [INPUT]: 依赖 L10n、SessionController 的 perform、savePreferences 与共享错误文案；依赖 Observation。
 * [OUTPUT]: 提供设置字段标识 SettingsField，以及保存入口 SettingsForm：按字段提交、按字段记录失败、生成语言与其他偏好的快照绑定。
 * [POS]: 设置四个分区共用的唯一保存边界。失败文案从控制器移入所属字段，页面底部不再重复显示。
 *        每次失败产生新的失败值，驱动所属分区重新读取快照；视图身份不变，控件不重建。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Observation
import SwiftUI

/// 设置页的一行对应一个字段标识。同一行的开关与数值共用一个标识。
enum SettingsField: Hashable, Sendable {
    case language, loginItem
    case showsTitle, idleDisplay, pausedDisplay, alertStyle
    case paceColor, paceMode, paceAttention, paceCritical
    case startReminder, pauseReminder, wrapUp
    case dayStart
}

@Observable @MainActor
final class SettingsForm {
    /// attempt 区分连续两次相同的失败，保证第二次失败同样触发回读。
    struct Failure: Equatable {
        let message: String
        let attempt: Int
    }

    @ObservationIgnored let controller: SessionController
    private(set) var failures: [SettingsField: Failure] = [:]
    @ObservationIgnored private var attempts = 0

    init(controller: SessionController) { self.controller = controller }

    // MARK: - 提交

    /// 经控制器执行一次保存。成功清除该字段的失败；失败只标记该字段。
    @discardableResult
    func commit(_ field: SettingsField, _ action: () throws -> Void) -> Bool {
        if controller.perform(action) {
            failures[field] = nil
            return true
        }
        attempts += 1
        failures[field] = Failure(message: controller.errorMessage ?? L10n.text("保存失败。", "Couldn’t save."), attempt: attempts)
        // 文案已归属到字段行。清除共享错误，其他页面不重复显示。
        controller.errorMessage = nil
        return false
    }

    func failure(_ field: SettingsField) -> String? { failures[field]?.message }

    /// 切换分区时丢弃旧分区的失败提示。
    func clearFailures() { failures.removeAll() }

    // MARK: - 偏好绑定

    /// 读取始终来自当前快照。写入基于最新偏好只改一个字段，其他字段保持原值。
    func preference<Value>(_ keyPath: WritableKeyPath<ReminderPreferences, Value>,
                           field: SettingsField) -> Binding<Value> {
        Binding(get: { self.controller.snapshot.reminderPreferences[keyPath: keyPath] }, set: { value in
            var next = self.controller.snapshot.reminderPreferences
            next[keyPath: keyPath] = value
            self.commit(field) { try self.controller.savePreferences(next) }
        })
    }

    var language: Binding<AppLanguage> {
        let preference = preference(\.language, field: .language)
        return Binding(get: { preference.wrappedValue ?? .current },
                       set: { preference.wrappedValue = $0 })
    }

    var dayStartHour: Binding<Int> {
        Binding(get: { self.controller.snapshot.dayStartHour }, set: { hour in
            self.commit(.dayStart) { try self.controller.saveDayStartHour(hour) }
        })
    }
}
