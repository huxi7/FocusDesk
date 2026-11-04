/**
 * [INPUT]: 依赖 EditorSheet、恢复依据、TimeRangeFields 与 resolveRecovery 动作。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 提供共享间距的恢复表单；片段卡片只保留一层灰底。
 * [POS]: 仅提交用户核实的时间；恢复后是否继续由用户决定。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct RecoveryEditor: View {
    @Bindable var controller: SessionController
    @Environment(\.dismiss) private var dismiss
    @ViewState private var choice: Choice = .exclude
    @ViewState private var ranges: [TimeRange] = []

    private enum Choice { case exclude, all, custom }
    private var recovery: RecoveryRecord? { controller.snapshot.recovery }
    private var timeZone: TimeZone { FocusPresentation.timeZone(for: controller.snapshot) }
    private var pendingRange: TimeRange? {
        guard let start = recovery?.pendingStart, let end = recovery?.pendingEnd, start < end else { return nil }
        return TimeRange(start: start, end: end)
    }

    var body: some View {
        EditorSheet(title: "核对专注时间", controller: controller, width: FocusDesign.recordEditorWidth) {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                GroupBox {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        if let session = controller.currentSession {
                            EditorRow("事项") { Text(session.title) }
                            EditorRow("已确认专注") { Text(TimeMath.formatDuration(TimeMath.duration(of: session, at: controller.now))) }
                        }
                        Text("待确认区间尚未计入统计。核对完成后，这条记录保持暂停。")
                            .foregroundStyle(.secondary)
                    }
                } label: { Text("已保留") }
                GroupBox {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        if let pendingRange {
                            Text(FocusPresentation.range(pendingRange.start, pendingRange.end, timeZone: timeZone))
                                .monospacedDigit()
                                .textSelection(.enabled)
                            EditorRow("区间长度") { Text(TimeMath.formatDuration(pendingRange.end.timeIntervalSince(pendingRange.start))) }
                        }
                        if let reason = recovery?.reason, !reason.isEmpty {
                            Text(reason).font(.callout).foregroundStyle(.secondary)
                        }
                        Picker("如何计入", selection: $choice) {
                            Text("排除全部").tag(Choice.exclude)
                            Text("确认全部是专注时间").tag(Choice.all).disabled(pendingRange == nil)
                            Text("编辑实际工作的片段").tag(Choice.custom).disabled(pendingRange == nil)
                        }
                        .pickerStyle(.radioGroup)
                        .accessibilityIdentifier("recovery.choice")
                    }
                } label: { Text("待确认区间") }
                if choice == .custom, let pendingRange {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        Text("实际专注片段").font(FocusDesign.sectionTitle)
                        TimeRangeFields(ranges: $ranges, timeZone: timeZone, bounds: pendingRange.start...pendingRange.end)
                        Button(ranges.isEmpty ? "添加片段" : "拆分最长片段", systemImage: "plus") { splitRange() }
                            .disabled(!ranges.isEmpty && ranges.allSatisfy { $0.end.timeIntervalSince($0.start) < 2 })
                            .accessibilityIdentifier("recovery.addRange")
                        Text("可拆分为多段，再调整各段起止时间。未包含的间隔不会计入专注。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } actions: {
            Button("稍后核对", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button("确认并保持暂停", action: resolve)
                .keyboardShortcut(.defaultAction)
                .disabled(!controller.isRecovering || (choice == .custom && ranges.isEmpty))
                .accessibilityIdentifier("recovery.confirm")
        }
        .onAppear { if ranges.isEmpty, let pendingRange { ranges = [pendingRange] } }
        .onChange(of: controller.isRecovering) { _, recovering in if !recovering { dismiss() } }
    }

    private func splitRange() {
        guard let pendingRange else { return }
        guard let index = ranges.indices.max(by: {
            ranges[$0].end.timeIntervalSince(ranges[$0].start) < ranges[$1].end.timeIntervalSince(ranges[$1].start)
        }) else {
            ranges = [pendingRange]
            return
        }
        let original = ranges[index]
        let middle = original.start.addingTimeInterval(original.end.timeIntervalSince(original.start) / 2)
        ranges[index].end = middle
        ranges.append(TimeRange(start: middle, end: original.end))
        ranges.sort { $0.start < $1.start }
    }

    private func resolve() {
        let accepted: [TimeRange]
        switch choice {
        case .exclude: accepted = []
        case .all: accepted = pendingRange.map { [$0] } ?? []
        case .custom: accepted = ranges
        }
        if controller.perform({ try controller.resolveRecovery(ranges: accepted) }) { dismiss() }
    }
}
