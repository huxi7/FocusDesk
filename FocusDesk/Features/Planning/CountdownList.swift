/**
 * [INPUT]: 依赖 L10n 的中英文文案、FocusDesign、计划快照、DayBoundary 的统计日、最新记录动作与统一导航。
 * [OUTPUT]: 提供整行编辑、明确的浮窗显示标记、归档恢复与撤销反馈。
 * [POS]: 列表只以 ID 记住归档反馈；恢复不写回旧记录或旧快照；标题行切换活动与归档，列表首尾只取卡片内边距。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CountdownList: View {
    struct PreviewFixtures {
        var showArchived = false
        var undoCountdownID: UUID?
    }

    @Bindable var controller: SessionController
    let plan: FocusPlanController
    @Bindable var navigation: WorkbenchNavigation
    @ViewState private var showArchived: Bool
    @ViewState private var lastArchivedID: UUID?

    init(controller: SessionController, plan: FocusPlanController, navigation: WorkbenchNavigation,
         previewFixtures: PreviewFixtures? = nil) {
        self.controller = controller
        self.plan = plan
        self.navigation = navigation
        _showArchived = State(initialValue: previewFixtures?.showArchived ?? false)
        _lastArchivedID = State(initialValue: previewFixtures?.undoCountdownID)
    }

    private var active: [CountdownRecord] {
        sorted(controller.snapshot.countdowns.filter { !$0.isArchived })
    }
    private var archived: [CountdownRecord] {
        sorted(controller.snapshot.countdowns.filter(\.isArchived))
    }
    private var lastArchived: CountdownRecord? {
        controller.snapshot.countdowns.first { $0.id == lastArchivedID && $0.isArchived }
    }
    private var hasOnlyArchived: Bool {
        !controller.snapshot.countdowns.isEmpty && controller.snapshot.countdowns.allSatisfy(\.isArchived)
    }
    private var zone: TimeZone { FocusPresentation.timeZone(for: controller.snapshot) }

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            HStack {
                Text(L10n.text("倒计时", "Countdowns")).font(.headline)
                Spacer()
                if !archived.isEmpty {
                    Picker(L10n.text("倒计时范围", "Countdown status"), selection: $showArchived) {
                        Text(L10n.text("进行中", "Active")).tag(false)
                        Text(L10n.text("已归档", "Archived")).tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                    .accessibilityIdentifier("countdown.scope")
                }
                Button(L10n.text("添加", "Add"), systemImage: "plus", action: add)
                    .help(L10n.text("添加倒计时", "Add countdown"))
                    .accessibilityIdentifier("countdown.add")
            }
            if let lastArchived {
                HStack(spacing: FocusDesign.Space.row) {
                    Text(L10n.text("已归档「\(lastArchived.title)」", "Archived “\(lastArchived.title)”"))
                        .font(FocusDesign.detail).foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(L10n.text("撤销", "Undo")) { restore(lastArchived.id) }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("countdown.undoArchive")
                }
                .accessibilityIdentifier("countdown.archiveFeedback")
            }
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                let records = showArchived && !archived.isEmpty ? archived : active
                FocusSurface {
                    if records.isEmpty {
                        Text(archived.isEmpty ? L10n.text("暂无倒计时", "No countdowns yet") : L10n.text("暂无进行中的倒计时", "No active countdowns"))
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        rows(records, now: now)
                    }
                }
            }
        }
        .onChange(of: hasOnlyArchived, initial: true) { _, onlyArchived in
            if onlyArchived { showArchived = true }
        }
        .onChange(of: controller.snapshot.countdowns) { previous, updated in
            let oldIDs = Set(previous.map(\.id))
            if !updated.contains(where: \.isArchived) || updated.contains(where: { !$0.isArchived && !oldIDs.contains($0.id) }) {
                showArchived = false
            }
            let activeIDs = Set(previous.filter { !$0.isArchived }.map(\.id))
            if let archived = updated.last(where: { $0.isArchived && activeIDs.contains($0.id) }) {
                lastArchivedID = archived.id
            } else if let lastArchivedID, !updated.contains(where: { $0.id == lastArchivedID && $0.isArchived }) {
                self.lastArchivedID = nil
            }
        }
    }

    private func rows(_ records: [CountdownRecord], now: Date) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                if index > 0 { Divider() }
                HStack(spacing: FocusDesign.Space.row) {
                    Button { navigation.showCountdownEditor(record) } label: {
                        rowSummary(record, now: now)
                            .padding(.top, index == 0 ? 0 : FocusDesign.Space.control)
                            .padding(.bottom, index == records.count - 1 ? 0 : FocusDesign.Space.control)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(L10n.text("编辑倒计时", "Edit countdown"))
                    .accessibilityIdentifier("countdown.edit.\(record.id.uuidString)")
                    if record.isArchived {
                        Button(L10n.text("恢复", "Restore")) { restore(record.id) }
                            .buttonStyle(.borderless)
                            .help(L10n.text("恢复后默认不在浮窗显示", "Restoring won’t pin this countdown to the timer"))
                            .accessibilityIdentifier("countdown.restore.\(record.id.uuidString)")
                    }
                }
            }
        }
    }

    private func rowSummary(_ record: CountdownRecord, now: Date) -> some View {
        HStack(spacing: FocusDesign.Space.row) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.tight) {
                Text(record.title).font(.body.weight(.medium)).lineLimit(2)
                Text(FocusPresentation.dayLabel(record.targetDay.date(in: zone), timeZone: zone, format: "yyyy年M月d日"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: FocusDesign.Space.tight) {
                Text(record.remainingLabel(on: DayBoundary(controller.snapshot).day(containing: now)))
                    .font(.body.weight(.medium)).monospacedDigit()
                if record.isPinned && !record.isArchived {
                    Label(L10n.text("浮窗显示", "Pinned to timer"), systemImage: "pin.fill")
                        .font(.caption).foregroundStyle(Color.accentColor)
                        .accessibilityIdentifier("countdown.pinned.\(record.id.uuidString)")
                }
            }.fixedSize()
            Image(systemName: "chevron.right")
                .font(.caption).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func restore(_ id: UUID) {
        guard let latest = controller.snapshot.countdowns.first(where: { $0.id == id && $0.isArchived }) else { return }
        if controller.perform({ try plan.toggleArchive(latest) }), lastArchivedID == id {
            lastArchivedID = nil
        }
    }

    private func add() {
        navigation.addCountdown(in: controller.snapshot, now: controller.now)
    }

    private func sorted(_ records: [CountdownRecord]) -> [CountdownRecord] {
        records.sorted {
            if $0.targetDay != $1.targetDay { return $0.targetDay < $1.targetDay }
            let comparison = $0.title.localizedStandardCompare($1.title)
            return comparison == .orderedSame ? $0.id.uuidString < $1.id.uuidString : comparison == .orderedAscending
        }
    }
}
