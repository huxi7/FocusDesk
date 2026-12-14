/**
 * [INPUT]: 依赖 L10n、FocusDesign、原生日期控件与 TimeRange 草稿绑定。
 * [OUTPUT]: 单层片段卡片以细线分隔摘要和时间；起止宽窗并列，窄窗分行。
 * [POS]: 历史编辑和异常恢复共享此表单；控制器执行最终校验。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct TimeRangeFields: View {
    @Binding var ranges: [TimeRange]
    let timeZone: TimeZone
    var bounds: ClosedRange<Date>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            if ranges.isEmpty {
                Text(L10n.text("尚未填写专注片段。", "No focus intervals yet."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(ranges.enumerated()), id: \.element.id) { index, range in
                if let binding = binding(for: range.id) {
                    FocusSurface {
                        VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                            HStack(spacing: FocusDesign.Space.control) {
                                Text(L10n.text("片段 \(index + 1)", "Interval \(index + 1)")).font(FocusDesign.sectionTitle)
                                Text(TimeMath.formatDuration(max(0, range.end.timeIntervalSince(range.start))))
                                    .font(FocusDesign.detail.monospacedDigit()).foregroundStyle(.secondary)
                                Spacer()
                                if ranges.count > 1 {
                                    Button(L10n.text("移除", "Remove"), systemImage: "minus.circle") {
                                        ranges.removeAll { $0.id == range.id }
                                    }
                                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                                    .help(L10n.text("移除片段 \(index + 1)", "Remove interval \(index + 1)"))
                                    .accessibilityIdentifier("editor.removeRange.\(range.id.uuidString)")
                                }
                            }
                            Divider()
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .top, spacing: FocusDesign.Space.group) {
                                    VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                                        Text(L10n.text("开始", "Start"))
                                        dateField(L10n.text("开始", "Start"), selection: binding.start, index: index)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                                        Text(L10n.text("结束", "End"))
                                        dateField(L10n.text("结束", "End"), selection: binding.end, index: index)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                                VStack(spacing: FocusDesign.Space.row) {
                                    EditorRow(L10n.text("开始", "Start")) { dateField(L10n.text("开始", "Start"), selection: binding.start, index: index) }
                                    EditorRow(L10n.text("结束", "End")) { dateField(L10n.text("结束", "End"), selection: binding.end, index: index) }
                                }
                            }
                        }
                    }
                    .id(range.id)
                }
            }
        }
        .environment(\.timeZone, timeZone)
        .environment(\.calendar, TimeMath.calendar(timeZone: timeZone))
    }

    private var allowedDates: ClosedRange<Date> {
        bounds ?? Date.distantPast...Date.distantFuture
    }

    private func dateField(_ title: String, selection: Binding<Date>, index: Int) -> some View {
        DatePicker(title, selection: selection, in: allowedDates, displayedComponents: [.date, .hourAndMinute])
            .labelsHidden().datePickerStyle(.field).fixedSize()
            .accessibilityLabel(L10n.text("片段 \(index + 1) \(title)时间", "Interval \(index + 1), \(title) time"))
    }

    private func binding(for id: UUID) -> Binding<TimeRange>? {
        guard let original = ranges.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { ranges.first { $0.id == id } ?? original }, set: { updated in
            guard let index = ranges.firstIndex(where: { $0.id == id }) else { return }
            ranges[index] = updated
        })
    }
}
