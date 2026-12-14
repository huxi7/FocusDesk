/**
 * [INPUT]: 依赖 L10n 的中英文文案、公历日期、DayBoundary 的今天、共享编辑控件与计划控制器快照。
 * [OUTPUT]: 提供名称、目标日期、整行展开的起算日期、浮窗显示与独立归档动作。
 * [POS]: 工作台弹层保留草稿；独立归档只提交最新记录的状态。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CountdownEditor: View {
    struct PreviewFixtures {
        var showStartDate = false
    }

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
    @ViewState private var showingStartDate: Bool
    @ViewState private var confirmingArchive = false

    init(controller: SessionController, plan: FocusPlanController, record: CountdownRecord,
         previewFixtures: PreviewFixtures? = nil) {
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
        _showingStartDate = State(initialValue: previewFixtures?.showStartDate ?? false)
    }

    private var zone: TimeZone { TimeZone(identifier: editingTimeZoneIdentifier) ?? .current }
    private var current: CountdownRecord? {
        controller.snapshot.countdowns.first { $0.id == original.id }
    }
    private var isArchived: Bool { baseline?.isArchived ?? original.isArchived }
    private var draft: CountdownRecord {
        // 日期控件给出所选公历日期，按日期换算，不按时刻归属统计日。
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

    var body: some View {
        EditorSheet(title: baseline == nil ? L10n.text("添加倒计时", "Add countdown") : L10n.text("编辑倒计时", "Edit countdown"), controller: controller) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                    EditorTextField(title: L10n.text("名称", "Name"), prompt: L10n.text("输入倒计时名称", "Enter a countdown name"), text: $title,
                                    identifier: "countdown.title")
                    VStack(alignment: .trailing, spacing: FocusDesign.Space.tight) {
                        EditorRow(L10n.text("目标日期", "Target date")) {
                            EditorDatePicker(title: L10n.text("目标日期", "Target date"), date: $target, identifier: "countdown.targetDate")
                        }
                        Text(draft.remainingLabel(on: DayBoundary(controller.snapshot).day(containing: controller.now)))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    DisclosureGroup(L10n.text("起算日期", "Start date"), isExpanded: $showingStartDate) {
                        EditorDatePicker(title: L10n.text("起算日期", "Start date"), date: $start, identifier: "countdown.startDate")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, FocusDesign.Space.control)
                    }
                    .disclosureGroupStyle(RowDisclosureStyle())
                    .font(FocusDesign.detail)
                    .accessibilityIdentifier("countdown.startDateDisclosure")
                }
                Divider()
                VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                    EditorToggle(title: L10n.text("在浮窗显示", "Show in timer"), isOn: $pinned, identifier: "countdown.pinned")
                        .disabled(isArchived || (!pinAvailable && !pinned))
                    if isArchived {
                        Text(L10n.text("已归档。恢复后可选择在浮窗显示。", "Restore this countdown to show it in the timer."))
                            .font(.caption).foregroundStyle(.secondary)
                    } else if !pinAvailable {
                        let names = otherPinned.map(\.title).joined(separator: L10n.text("、", ", "))
                        Text(L10n.text("浮窗已显示两项：\(names)。", "Both slots are taken by \(names)."))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if draft.startDay > draft.targetDay {
                    Label(L10n.text("目标日期不能早于起算日期", "The target date can’t be earlier than the start date."), systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.red)
                }
                if hasConflict {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                        Text(current == nil && baseline != nil
                             ? L10n.text("此倒计时已不存在。", "This countdown no longer exists.")
                             : L10n.text("此倒计时或统计时区已更改。", "This countdown or the time zone has changed."))
                            .font(.callout).foregroundStyle(.secondary)
                        if current != nil || baseline == nil {
                            Button(L10n.text("载入最新内容", "Reload"), action: reload)
                        }
                    }
                }
            }
        } actions: {
            if let baseline {
                Button(isArchived ? L10n.text("恢复", "Restore") : L10n.text("归档", "Archive"), systemImage: "archivebox") {
                    if draft != baseline { confirmingArchive = true } else { toggleArchive() }
                }
                .disabled(hasConflict)
                .accessibilityIdentifier(isArchived ? "countdown.restore" : "countdown.archive")
            }
            Spacer()
            Button(L10n.text("取消", "Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(baseline == nil ? L10n.text("添加", "Add") : L10n.text("保存", "Save"), action: save)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
                .accessibilityIdentifier("countdown.save")
        }
        .environment(\.timeZone, zone)
        .environment(\.calendar, TimeMath.calendar(timeZone: zone))
        .alert(L10n.text("放弃未保存的更改？", "Discard unsaved changes?"), isPresented: $confirmingArchive) {
            Button(L10n.text("取消", "Cancel"), role: .cancel) {}
            Button(isArchived ? L10n.text("放弃并恢复", "Discard and restore") : L10n.text("放弃并归档", "Discard and archive"), action: toggleArchive)
        }
        .onChange(of: target) { _, _ in
            if draft.startDay > draft.targetDay { showingStartDate = true }
        }
    }

    private func save() {
        guard canSave else { return }
        if controller.perform({ try plan.saveCountdown(draft) }) { dismiss() }
    }

    private func toggleArchive() {
        guard baseline != nil, !hasConflict, let current else { return }
        if controller.perform({ try plan.toggleArchive(current) }) { dismiss() }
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
