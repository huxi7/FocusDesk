/**
 * [INPUT]: 依赖 FocusDesign、计划快照、计划动作与统一导航。
 * [OUTPUT]: 提供只读日期摘要、明确编辑按钮和次级置顶归档菜单。
 * [POS]: 只呈现列表；编辑草稿和附属表单由工作台统一承载。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct CountdownList: View {
    @Bindable var controller: SessionController
    let plan: FocusPlanController
    @Bindable var navigation: WorkbenchNavigation
    @ViewState private var showArchived = false

    private var pinned: [CountdownRecord] {
        sorted(controller.snapshot.countdowns.filter { !$0.isArchived && $0.isPinned })
    }
    private var unpinned: [CountdownRecord] {
        sorted(controller.snapshot.countdowns.filter { !$0.isArchived && !$0.isPinned })
    }
    private var archived: [CountdownRecord] {
        sorted(controller.snapshot.countdowns.filter(\.isArchived))
    }
    private var hasOnlyArchived: Bool {
        !controller.snapshot.countdowns.isEmpty && controller.snapshot.countdowns.allSatisfy(\.isArchived)
    }
    private var zone: TimeZone { FocusPresentation.timeZone(for: controller.snapshot) }

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            HStack {
                Text("倒计时").font(.headline)
                Spacer()
                Button("添加", systemImage: "plus", action: add)
                    .help("添加倒计时")
                    .accessibilityIdentifier("countdown.add")
            }
            SessionTimeView(controller: controller, refreshIdleDate: true) { now in
                VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                    if pinned.isEmpty && unpinned.isEmpty {
                        FocusSurface {
                            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                                Text(archived.isEmpty ? "暂无倒计时" : "暂无进行中的倒计时")
                                    .font(.callout.weight(.medium))
                                Text(archived.isEmpty ? "添加截止日期，在浮窗里查看还剩多少天。" : "已归档的日期保留在下方。")
                                    .font(.callout).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if !pinned.isEmpty {
                        countdownGroup(pinned, title: "浮窗显示 · \(pinned.count)/2", now: now)
                    }
                    if !unpinned.isEmpty {
                        countdownGroup(unpinned, title: pinned.isEmpty ? "全部倒计时" : "其他倒计时", now: now)
                    }
                    if !archived.isEmpty {
                        DisclosureGroup("已归档（\(archived.count)）", isExpanded: $showArchived) {
                            FocusSurface { rows(archived, now: now) }
                                .padding(.top, 8)
                        }
                        .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .onChange(of: hasOnlyArchived, initial: true) { _, onlyArchived in
            if onlyArchived { showArchived = true }
        }
    }

    private func countdownGroup(_ records: [CountdownRecord], title: String, now: Date) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            FocusSurface { rows(records, now: now) }
        }
    }

    private func rows(_ records: [CountdownRecord], now: Date) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                if index > 0 { Divider() }
                row(record, now: now)
            }
        }
    }

    private func row(_ record: CountdownRecord, now: Date) -> some View {
        let today = CalendarDay(now, timeZone: zone)
        return HStack(spacing: FocusDesign.Space.row) {
            VStack(alignment: .leading, spacing: 5) {
                Text(record.title).font(.body.weight(.medium)).lineLimit(2)
                Text(FocusPresentation.dayLabel(record.targetDay.date(in: zone), timeZone: zone, format: "yyyy年M月d日"))
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(record.remainingLabel(on: today))
                .font(.callout.weight(.medium)).monospacedDigit().fixedSize()
            Button("编辑") { navigation.showCountdownEditor(record) }
                .buttonStyle(.borderless).padding(.leading, 8)
                .accessibilityIdentifier("countdown.edit.\(record.id.uuidString)")
            Menu {
                if record.isArchived {
                    Button("恢复倒计时", systemImage: "arrow.uturn.backward") {
                        _ = controller.perform { try plan.toggleArchive(record) }
                    }
                } else {
                    Button(record.isPinned ? "从浮窗移除" : "在浮窗显示", systemImage: record.isPinned ? "pin.slash" : "pin") {
                        _ = controller.perform { try plan.togglePin(record) }
                    }
                    .disabled(!record.isPinned && pinned.count >= 2)
                    .accessibilityIdentifier("countdown.pin.\(record.id.uuidString)")
                    if !record.isPinned && pinned.count >= 2 {
                        Text("浮窗已显示两项")
                    }
                    Button("归档倒计时", systemImage: "archivebox") {
                        _ = controller.perform { try plan.toggleArchive(record) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("更多操作").accessibilityLabel("\(record.title)的更多操作")
        }
        .padding(.vertical, FocusDesign.Space.control)
        .accessibilityElement(children: .contain)
    }

    private func add() {
        navigation.addCountdown(in: controller.snapshot, now: controller.now)
    }

    private func sorted(_ records: [CountdownRecord]) -> [CountdownRecord] {
        records.sorted {
            if $0.targetDay != $1.targetDay { return $0.targetDay < $1.targetDay }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }
}
