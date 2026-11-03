/**
 * [INPUT]: 依赖 SwiftUI 的日期控件与 TimeRange 草稿绑定。
 * [OUTPUT]: 提供并列起止时间、片段时长与多片段移除动作。
 * [POS]: 历史编辑和异常恢复共享此表单；控制器执行最终校验。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct TimeRangeFields: View {
    @Binding var ranges: [TimeRange]
    let timeZone: TimeZone
    var bounds: ClosedRange<Date>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if ranges.isEmpty {
                Text("尚未填写专注片段。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(ranges.enumerated()), id: \.element.id) { index, range in
                if let binding = binding(for: range.id) {
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("片段 \(index + 1)")
                                .font(.callout.weight(.medium))
                            Text(TimeMath.formatDuration(max(0, range.end.timeIntervalSince(range.start))))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            if ranges.count > 1 {
                            Button("移除片段 \(index + 1)", systemImage: "minus.circle") {
                                ranges.removeAll { $0.id == range.id }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("移除这段时间")
                            }
                        }
                        HStack(alignment: .top, spacing: 20) {
                            EditorField("开始") {
                                DatePicker("开始", selection: binding.start, in: allowedDates, displayedComponents: [.date, .hourAndMinute])
                                    .labelsHidden().datePickerStyle(.compact)
                                    .accessibilityLabel("片段 \(index + 1) 开始时间")
                            }
                            EditorField("结束") {
                                DatePicker("结束", selection: binding.end, in: allowedDates, displayedComponents: [.date, .hourAndMinute])
                                    .labelsHidden().datePickerStyle(.compact)
                                    .accessibilityLabel("片段 \(index + 1) 结束时间")
                            }
                        }
                    }
                }
            }
        }
        .environment(\.timeZone, timeZone)
        .environment(\.calendar, TimeMath.calendar(timeZone: timeZone))
    }

    private var allowedDates: ClosedRange<Date> {
        bounds ?? Date.distantPast...Date.distantFuture
    }

    private func binding(for id: UUID) -> Binding<TimeRange>? {
        guard let original = ranges.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { ranges.first { $0.id == id } ?? original }, set: { updated in
            guard let index = ranges.firstIndex(where: { $0.id == id }) else { return }
            ranges[index] = updated
        })
    }
}
