/**
 * [INPUT]: 依赖公历日期、统一分组表单与计划控制器快照。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供名称与日期分组、直达月历及独立浮窗选项。
 * [POS]: 工作台附属表单持有草稿；外部记录变化后阻止旧草稿覆盖。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CountdownEditor: View {
    @Bindable var controller: SessionController
    let plan: FocusPlanController
    let original: CountdownRecord
    @Environment(\.dismiss) private var dismiss
    @ViewState private var title: String
    @ViewState private var start: Date
    @ViewState private var target: Date
    @ViewState private var pinned: Bool
    @ViewState private var baseline: CountdownRecord?
    @ViewState private var editingTimeZoneIdentifier: String
    @ViewState private var showingStartDate = false
    @FocusState private var focused: Bool

    init(controller: SessionController, plan: FocusPlanController, record: CountdownRecord) {
        self.controller = controller
        self.plan = plan
        original = record
        let zone = FocusPresentation.timeZone(for: controller.snapshot)
        let existing = controller.snapshot.countdowns.first { $0.id == record.id }
        let editing = existing ?? record
        _title = State(initialValue: editing.title)
        _start = State(initialValue: editing.startDay.date(in: zone))
        _target = State(initialValue: editing.targetDay.date(in: zone))
        _pinned = State(initialValue: editing.isPinned && !editing.isArchived)
        // 新建入口始终传空名称；已命名但消失的记录不能作为新记录复活。
        _baseline = State(initialValue: existing ?? (record.title.isEmpty ? nil : record))
        _editingTimeZoneIdentifier = State(initialValue: zone.identifier)
    }

    private var zone: TimeZone { TimeZone(identifier: editingTimeZoneIdentifier) ?? .current }
    private var current: CountdownRecord? {
        controller.snapshot.countdowns.first { $0.id == original.id }
    }
    private var isArchived: Bool { baseline?.isArchived ?? original.isArchived }
    private var draft: CountdownRecord {
        CountdownRecord(id: original.id, title: title, startDay: CalendarDay(start, timeZone: zone),
                        targetDay: CalendarDay(target, timeZone: zone),
                        isPinned: !isArchived && pinned, isArchived: isArchived)
    }
    private var otherPinned: [CountdownRecord] {
        controller.snapshot.countdowns.filter { $0.id != original.id && $0.isPinned && !$0.isArchived }
    }
    private var pinAvailable: Bool { otherPinned.count < 2 }
    private var hasConflict: Bool {
        baseline != current || editingTimeZoneIdentifier != controller.snapshot.timeZoneIdentifier
    }
    private var hasValidFields: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.startDay <= draft.targetDay
    }
    private var canSave: Bool {
        hasValidFields && !hasConflict && (isArchived || !pinned || pinAvailable)
    }
    private var hasChanges: Bool {
        guard let baseline else { return true }
        return draft != baseline
    }
    var body: some View {
        EditorSheet(title: baseline == nil ? "添加倒计时" : "编辑倒计时", controller: controller) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                FocusSurface {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                        EditorRow("名称") {
                            TextField("例如：考试、项目截止日", text: $title)
                                .focused($focused)
                                .accessibilityLabel("倒计时名称")
                                .accessibilityIdentifier("countdown.title")
                        }
                        EditorRow("目标日期") {
                            EditorDatePicker(title: "目标日期", date: $target, identifier: "countdown.targetDate")
                        }
                        EditorRow("剩余时间") {
                            Text(draft.remainingLabel(on: CalendarDay(controller.now, timeZone: zone)))
                                .font(FocusDesign.detail).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                FocusSurface {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                        EditorToggle(title: "在浮窗显示", isOn: $pinned, identifier: "countdown.pinned")
                            .disabled(isArchived || (!pinAvailable && !pinned))
                        if isArchived {
                            Text("已归档").font(.caption).foregroundStyle(.secondary)
                        } else if !pinAvailable {
                            Text("浮窗已显示两项：\(otherPinned.map(\.title).joined(separator: "、"))。")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                DisclosureGroup("起算日期", isExpanded: $showingStartDate) {
                    FocusSurface {
                        EditorRow("起算日期") {
                            EditorDatePicker(title: "起算日期", date: $start, identifier: "countdown.startDate")
                        }
                    }.padding(.top, FocusDesign.Space.control)
                }.font(FocusDesign.detail)
                if draft.startDay > draft.targetDay {
                    Label("目标日期不能早于起算日期", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.red)
                }
                if hasConflict {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(current == nil && baseline != nil ? "此倒计时已不存在。" : "此倒计时或统计时区已更改。")
                            .font(.callout).foregroundStyle(.secondary)
                        if current != nil || baseline == nil {
                            Button("载入最新内容", action: reload)
                        }
                    }
                }
            }
        } actions: {
            if baseline != nil {
                Button(archiveActionTitle, action: toggleArchive)
                    .buttonStyle(.borderless)
                    .disabled(!hasValidFields || hasConflict)
                    .accessibilityIdentifier("countdown.archive")
            }
            Spacer()
            Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(baseline == nil ? "添加" : "保存", action: save)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
                .accessibilityIdentifier("countdown.save")
        }
        .environment(\.timeZone, zone)
        .environment(\.calendar, TimeMath.calendar(timeZone: zone))
        .onAppear { focused = true }
        .onChange(of: target) { _, _ in
            if draft.startDay > draft.targetDay { showingStartDate = true }
        }
    }

    private var archiveActionTitle: String {
        if isArchived { return hasChanges ? "保存并恢复" : "恢复倒计时" }
        return hasChanges ? "保存并归档" : "归档倒计时"
    }

    private func save() {
        guard canSave else { return }
        if controller.perform({ try plan.saveCountdown(draft) }) { dismiss() }
    }

    private func toggleArchive() {
        guard baseline != nil, !hasConflict, hasValidFields else { return }
        var value = draft
        value.isArchived.toggle()
        value.isPinned = false
        if controller.perform({ try plan.saveCountdown(value) }) { dismiss() }
    }

    private func reload() {
        let updatedZone = FocusPresentation.timeZone(for: controller.snapshot)
        if let current {
            title = current.title
            start = current.startDay.date(in: updatedZone)
            target = current.targetDay.date(in: updatedZone)
            pinned = current.isPinned && !current.isArchived
            baseline = current
        } else if baseline == nil {
            let startDay = CalendarDay(start, timeZone: zone)
            let targetDay = CalendarDay(target, timeZone: zone)
            start = startDay.date(in: updatedZone)
            target = targetDay.date(in: updatedZone)
        }
        editingTimeZoneIdentifier = updatedZone.identifier
    }
}
