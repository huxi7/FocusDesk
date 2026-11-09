/**
 * [INPUT]: 依赖控制器保存边界、用户草稿、快照校验与 DayBoundary 的日界范围。
 * [OUTPUT]: 提供补记、时间修正、备注基线校验、分类、日界和替换恢复。
 * [POS]: 备注按字段比较后串行提交；旧调用省略基线仍可保存。日界只改派生统计，不改写记录。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

extension SessionController {
    func saveSession(id: UUID?, draft: SessionDraft) throws {
        try requireResolved()
        let reading = try checkedReading()
        let title = try validateTitle(draft.title)
        try validateCategory(draft.categoryID)
        var next = snapshot
        let existing = id.flatMap { id in next.sessions.first { $0.id == id } }
        if id != nil && existing == nil { throw FocusDeskError.invalid("记录已不存在。") }
        guard existing?.status != .running else { throw FocusDeskError.invalid("请先暂停，再修改当前记录。") }
        guard !draft.ranges.isEmpty || existing != nil else { throw FocusDeskError.invalid("补记至少需要一个专注片段。") }
        for range in draft.ranges {
            guard range.start < range.end else { throw FocusDeskError.invalid("结束时间必须晚于开始时间。") }
            guard range.end <= reading.wall else { throw FocusDeskError.invalid("不能记录未来的时间。") }
        }
        let sessionID = existing?.id ?? UUID()
        var edited = SessionRecord(id: sessionID, title: title, categoryID: draft.categoryID,
            note: draft.note, status: existing?.status ?? .ended,
            createdAt: existing?.createdAt ?? draft.ranges.map(\.start).min() ?? reading.wall,
            endedAt: existing?.status == .paused ? nil : draft.ranges.map(\.end).max() ?? reading.wall,
            updatedAt: reading.wall, source: existing?.source ?? .manual, isEdited: existing != nil)
        edited.segments = draft.ranges.sorted { $0.start < $1.start }.map { range in
            SegmentRecord(sessionID: sessionID, startedAt: range.start, endedAt: range.end,
                source: existing?.source ?? .manual, isEdited: existing != nil)
        }
        if let index = next.sessions.firstIndex(where: { $0.id == sessionID }) { next.sessions[index] = edited }
        else { next.sessions.append(edited) }
        try commit(next, at: reading)
    }

    func updateNote(id: UUID, note: String, expectedNote: String? = nil) throws {
        var next = snapshot
        guard let index = next.sessions.firstIndex(where: { $0.id == id }) else { throw FocusDeskError.invalid("记录已不存在。") }
        if let expectedNote, next.sessions[index].note != expectedNote {
            throw FocusDeskError.invalid("备注已在其他位置更新，请重新载入最新备注后再保存。")
        }
        let reading = try checkedReading()
        next.sessions[index].note = note
        next.sessions[index].updatedAt = reading.wall
        try commit(next, at: reading)
    }

    func deleteSession(id: UUID) throws {
        try requireResolved()
        guard let session = snapshot.sessions.first(where: { $0.id == id }) else { return }
        guard session.status != .running else { throw FocusDeskError.invalid("请先暂停，再删除当前记录。") }
        var next = snapshot
        next.sessions.removeAll { $0.id == id }
        if next.recovery?.sessionID == id { next.recovery = nil }
        try commit(next, at: try checkedReading())
    }

    func saveCategory(id: UUID?, name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw FocusDeskError.invalid("请输入分类名称。") }
        let normalized = SnapshotValidator.normalizedName(name)
        guard !snapshot.categories.contains(where: { $0.id != id && SnapshotValidator.normalizedName($0.name) == normalized }) else {
            throw FocusDeskError.invalid("已有同名分类。")
        }
        let reading = try checkedReading()
        var next = snapshot
        if let id {
            guard let index = next.categories.firstIndex(where: { $0.id == id }) else { throw FocusDeskError.invalid("分类已不存在。") }
            next.categories[index].name = name
            next.categories[index].updatedAt = reading.wall
        } else {
            next.categories.append(CategoryRecord(name: name, createdAt: reading.wall, updatedAt: reading.wall))
        }
        try commit(next, at: reading)
    }

    func archiveCategory(id: UUID) throws {
        let reading = try checkedReading()
        var next = snapshot
        guard let index = next.categories.firstIndex(where: { $0.id == id }) else { return }
        next.categories[index].isArchived.toggle()
        next.categories[index].updatedAt = reading.wall
        try commit(next, at: reading)
    }

    func saveDayStartHour(_ hour: Int) throws {
        guard DayBoundary.startHours.contains(hour) else { throw FocusDeskError.invalid("一天开始时间应在 00:00 到 06:00 之间。") }
        guard hour != snapshot.dayStartHour else { return }
        let reading = try checkedReading()
        var next = snapshot
        next.dayStartHour = hour
        try commit(next, at: reading)
    }

    func replace(with incoming: WorkspaceSnapshot) throws {
        guard currentSession?.status != .running else { throw FocusDeskError.invalid("请先暂停计时并建立保护快照。") }
        let reading = clock.read()
        try SnapshotValidator.validate(incoming, now: reading.wall)
        let frozen = try SnapshotCodec.frozen(incoming, at: incoming.exportedAt)
        try commit(frozen, at: reading)
        draftTitle = ""
        draftCategoryID = nil
    }
}
