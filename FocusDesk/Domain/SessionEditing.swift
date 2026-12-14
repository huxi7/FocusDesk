/**
 * [INPUT]: L10n、依赖控制器保存边界、用户草稿、快照校验与 DayBoundary 的日界范围。
 * [OUTPUT]: 提供记录修正、删除及对应最近事项标记清理、分类与颜色、日界、提醒偏好、首件事项、到达、提醒账本、仪式账本与替换恢复。
 * [POS]: 每次从当前快照经 WorkspaceState 提交；保存失败不发布。日界变化按原时刻归日并取每日最早到达。
 *        备注核对字段基线；恢复核对完整保护基线，成功后发布工作区替换标识。
 *        账本合并到达后一起落盘；新增到达刷新备份，纯账本只保存检查点。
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
        if id != nil && existing == nil { throw FocusDeskError.invalid(L10n.text("记录已不存在。", "This record no longer exists.")) }
        guard existing?.status != .running else { throw FocusDeskError.invalid(L10n.text("请先暂停，再修改当前记录。", "Pause before editing this session.")) }
        guard !draft.ranges.isEmpty || existing != nil else { throw FocusDeskError.invalid(L10n.text("补记至少需要一个专注片段。", "Add at least one focus interval.")) }
        for range in draft.ranges {
            guard range.start < range.end else { throw FocusDeskError.invalid(L10n.text("结束时间必须晚于开始时间。", "The end time must be later than the start time.")) }
            guard range.end <= reading.wall else { throw FocusDeskError.invalid(L10n.text("不能记录未来的时间。", "You can’t log time in the future.")) }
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
        guard let index = next.sessions.firstIndex(where: { $0.id == id }) else { throw FocusDeskError.invalid(L10n.text("记录已不存在。", "This record no longer exists.")) }
        if let expectedNote, next.sessions[index].note != expectedNote {
            throw FocusDeskError.invalid(L10n.text("备注已在其他位置更新，请重新载入最新备注后再保存。", "This note changed elsewhere. Reload it before saving."))
        }
        let reading = try checkedReading()
        next.sessions[index].note = note
        next.sessions[index].updatedAt = reading.wall
        try commit(next, at: reading)
    }

    func deleteSession(id: UUID) throws {
        try requireResolved()
        guard let session = snapshot.sessions.first(where: { $0.id == id }) else { return }
        guard session.status != .running else { throw FocusDeskError.invalid(L10n.text("请先暂停，再删除当前记录。", "Pause before deleting this session.")) }
        var next = snapshot
        next.sessions.removeAll { $0.id == id }
        next.hiddenRecentSessionIDs.remove(id)
        if next.recovery?.sessionID == id { next.recovery = nil }
        try commit(next, at: try checkedReading())
    }

    func saveCategory(id: UUID?, name: String) throws {
        try saveCategory(id: id, name: name, colorToken: nil)
    }

    /// 编辑分类名称与颜色。colorToken 为 nil 时保留原值；新建时 nil 表示自动分配。
    func saveCategory(id: UUID?, name: String, colorToken: String?) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw FocusDeskError.invalid(L10n.text("请输入分类名称。", "Enter a category name.")) }
        let normalized = SnapshotValidator.normalizedName(name)
        guard !snapshot.categories.contains(where: { $0.id != id && SnapshotValidator.normalizedName($0.name) == normalized }) else {
            throw FocusDeskError.invalid(L10n.text("已有同名分类。", "A category with this name already exists."))
        }
        if let colorToken, !CategoryPalette.isValid(colorToken) {
            throw FocusDeskError.invalid(L10n.text("分类颜色无效。", "Invalid category color."))
        }
        let reading = try checkedReading()
        var next = snapshot
        if let id {
            guard let index = next.categories.firstIndex(where: { $0.id == id }) else { throw FocusDeskError.invalid(L10n.text("分类已不存在。", "This category no longer exists.")) }
            next.categories[index].name = name
            if let colorToken { next.categories[index].colorToken = colorToken }
            next.categories[index].updatedAt = reading.wall
        } else {
            // 新分类领取第一个未被使用的颜色；颜色只用于加速识别。
            let token = colorToken ?? CategoryPalette.nextToken(existing: next.categories.map(\.colorToken))
            next.categories.append(CategoryRecord(name: name, createdAt: reading.wall, updatedAt: reading.wall,
                                                  colorToken: token))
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

    /// 只有没有任何记录引用的分类才能删除。有记录时只能归档，避免历史记录变成孤儿。
    /// 每日目标统计的分类同样拒绝删除，不静默改写目标范围。
    func deleteCategory(id: UUID) throws {
        var next = snapshot
        guard let index = next.categories.firstIndex(where: { $0.id == id }) else { return }
        guard !next.sessions.contains(where: { $0.categoryID == id }) else {
            throw FocusDeskError.invalid(L10n.text("该分类已有记录，只能归档。", "This category has records. You can archive it."))
        }
        guard next.dailyGoal?.categoryIDs?.contains(id) != true else {
            throw FocusDeskError.invalid(L10n.text("每日目标正在统计该分类。请先在计划页调整目标范围。", "This category counts toward your daily goal. Update your goal in Plan first."))
        }
        next.categories.remove(at: index)
        try commit(next, at: try checkedReading())
        // 浮窗草稿不保留已删除的分类。
        if draftCategoryID == id { draftCategoryID = nil }
    }

    func saveDayStartHour(_ hour: Int) throws {
        guard DayBoundary.startHours.contains(hour) else { throw FocusDeskError.invalid(L10n.text("一天开始时间应在 00:00 到 06:00 之间。", "Choose a start time between 00:00 and 06:00.")) }
        guard hour != snapshot.dayStartHour else { return }
        let reading = try checkedReading()
        var next = snapshot
        next.dayStartHour = hour
        let boundary = DayBoundary(next)
        next.arrivals = Dictionary(grouping: next.arrivals, by: { boundary.day(containing: $0.arrivedAt) })
            .compactMap { day, arrivals in
                arrivals.map(\.arrivedAt).min().map { ArrivalRecord(day: day, arrivedAt: $0) }
            }
            .sorted { $0.day < $1.day }
        // 首件事项绑定用户安排的公历统计日，日界小时变化不移动安排。
        try commit(next, at: reading)
    }

    func replace(with incoming: WorkspaceSnapshot, expectedOriginal: WorkspaceSnapshot? = nil) throws {
        if let expectedOriginal, snapshot != expectedOriginal {
            throw FocusDeskError.invalid(L10n.text("保护后数据有变化，请更新保护快照后再次确认。", "Your data changed. Update the safety copy and confirm again."))
        }
        guard currentSession?.status != .running else { throw FocusDeskError.invalid(L10n.text("请先暂停计时并建立保护快照。", "Pause the timer and create a safety copy first.")) }
        let reading = clock.read()
        try SnapshotValidator.validate(incoming, now: reading.wall)
        let frozen = try SnapshotCodec.frozen(incoming, at: incoming.exportedAt)
        try commit(frozen, at: reading, kind: .replacement)
        draftTitle = ""
        draftCategoryID = nil
    }

    func savePreferences(_ preferences: ReminderPreferences) throws {
        var next = snapshot
        next.reminderPreferences = preferences
        try commit(next, at: try checkedReading())
    }

    func saveReminderLedger(_ ledger: [ReminderDayLedger], arrivals: [ArrivalRecord] = []) throws {
        guard ledger != snapshot.reminderLedger || !arrivals.isEmpty else { return }
        let reading = try checkedReading()
        var next = snapshot
        next.reminderLedger = ledger
        let boundary = DayBoundary(next)
        for arrival in arrivals {
            guard arrival.arrivedAt.timeIntervalSinceReferenceDate.isFinite else {
                throw FocusDeskError.invalid(L10n.text("到达时间值无效。", "Invalid arrival time."))
            }
            let mapped = ArrivalRecord(day: boundary.day(containing: arrival.arrivedAt), arrivedAt: arrival.arrivedAt)
            try SnapshotValidator.validateArrival(mapped, boundary: boundary, now: reading.wall)
            if let index = next.arrivals.firstIndex(where: { $0.day == mapped.day }) {
                next.arrivals[index].arrivedAt = min(next.arrivals[index].arrivedAt, mapped.arrivedAt)
            } else { next.arrivals.append(mapped) }
        }
        next.arrivals.sort { $0.day < $1.day }
        let hasArrivalChanges = next.arrivals != snapshot.arrivals
        guard ledger != snapshot.reminderLedger || hasArrivalChanges else { return }
        try commit(next, at: reading, kind: hasArrivalChanges ? .change : .checkpoint)
    }

    // MARK: - 仪式账本

    /// 收束一个统计日。账本只前进不后退。
    func completeRitual(for day: CalendarDay) throws {
        let reading = try checkedReading()
        var next = snapshot
        if next.ritualState.lastRitualDay.map({ $0 < day }) ?? true { next.ritualState.lastRitualDay = day }
        guard next != snapshot else { return }
        try commit(next, at: reading)
    }

    /// 登记当天已经庆祝。先保存再呈现，重启后不重复庆祝。
    func markCelebrated(_ day: CalendarDay) throws {
        guard snapshot.ritualState.lastCelebratedDay.map({ $0 < day }) ?? true else { return }
        let reading = try checkedReading()
        var next = snapshot
        next.ritualState.lastCelebratedDay = day
        try commit(next, at: reading)
    }

    func recordArrival(_ arrival: ArrivalRecord) throws {
        guard !snapshot.arrivals.contains(where: { $0.day == arrival.day }) else { return }
        let reading = try checkedReading()
        try SnapshotValidator.validateArrival(arrival, boundary: DayBoundary(snapshot), now: reading.wall)
        var next = snapshot
        next.arrivals.append(arrival)
        next.arrivals.sort { $0.day < $1.day }
        try commit(next, at: reading)
    }
}
