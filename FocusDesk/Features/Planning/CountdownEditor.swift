/**
 * [INPUT]: 依赖公历日期、DayBoundary 的今天、共享编辑控件与计划控制器快照。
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
        EditorSheet(title: baseline == nil ? "添加倒计时" : "编辑倒计时", controller: controller) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                    EditorTextField(title: "名称", prompt: "输入倒计时名称", text: $title,
                                    identifier: "countdown.title")
                    VStack(alignment: .trailing, spacing: FocusDesign.Space.tight) {
                        EditorRow("目标日期") {
                            EditorDatePicker(title: "目标日期", date: $target, identifier: "countdown.targetDate")
                        }
                        Text(draft.remainingLabel(on: DayBoundary(controller.snapshot).day(containing: controller.now)))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    DisclosureGroup("起算日期", isExpanded: $showingStartDate) {
                        EditorDatePicker(title: "起算日期", date: $start, identifier: "countdown.startDate")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, FocusDesign.Space.control)
                    }
                    .disclosureGroupStyle(RowDisclosureStyle())
                    .font(FocusDesign.detail)
                    .accessibilityIdentifier("countdown.startDateDisclosure")
                }
                Divider()
                VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                    EditorToggle(title: "在浮窗显示", isOn: $pinned, identifier: "countdown.pinned")
                        .disabled(isArchived || (!pinAvailable && !pinned))
                    if isArchived {
                        Text("已归档。恢复后可选择在浮窗显示。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if !pinAvailable {
                        Text("浮窗已显示两项：\(otherPinned.map(\.title).joined(separator: "、"))。")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if draft.startDay > draft.targetDay {
                    Label("目标日期不能早于起算日期", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.red)
                }
                if hasConflict {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                        Text(current == nil && baseline != nil ? "此倒计时已不存在。" : "此倒计时或统计时区已更改。")
                            .font(.callout).foregroundStyle(.secondary)
                        if current != nil || baseline == nil {
                            Button("载入最新内容", action: reload)
                        }
                    }
                }
            }
        } actions: {
            if let baseline {
                Button(isArchived ? "恢复" : "归档", systemImage: "archivebox") {
                    if draft != baseline { confirmingArchive = true } else { toggleArchive() }
                }
                .disabled(hasConflict)
                .accessibilityIdentifier(isArchived ? "countdown.restore" : "countdown.archive")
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
        .alert("放弃未保存的更改？", isPresented: $confirmingArchive) {
            Button("取消", role: .cancel) {}
            Button(isArchived ? "放弃并恢复" : "放弃并归档", action: toggleArchive)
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
