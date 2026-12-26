/**
 * [INPUT]: 依赖 L10n、记录基线与草稿、计时控制器、快照校验和 DayBoundary。
 * [OUTPUT]: 提供计时中改名与改分类、记录补记与修正、删除与最近事项标记清理。
 *           提交分类、日界、提醒、到达、仪式账本与工作区恢复。
 * [POS]: 浮窗和备注核对单个字段。整条修正与删除核对载入时的记录。
 *        WorkspaceState 只发布成功提交的快照。恢复成功后发布工作区替换标识。
 *        账本合并到达后一起落盘；新增到达刷新备份，纯账本只保存检查点。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation

extension SessionController {
    func updateCurrentTitle(id: UUID, title: String, expectedTitle: String) throws {
        try updateCurrentSession(id: id) { session in
            guard session.title == expectedTitle else {
                throw FocusDeskError.invalid(L10n.text("事项名称已更改，请重新编辑。", "The task name changed. Edit it again."))
            }
            session.title = try validateTitle(title)
        }
    }

    func updateCurrentCategory(id: UUID, categoryID: UUID?, expectedCategoryID: UUID?) throws {
        try updateCurrentSession(id: id) { session in
            guard session.categoryID == expectedCategoryID else {
                throw FocusDeskError.invalid(L10n.text("事项分类已更改，请重新选择。", "The category changed. Choose it again."))
            }
            try validateEditedCategory(categoryID, keeping: session.categoryID)
            session.categoryID = categoryID
        }
    }

    /// 单字段编辑从最新记录出发，保留计时片段、备注与恢复检查点。
    private func updateCurrentSession(id: UUID, edit: (inout SessionRecord) throws -> Void) throws {
        try requireResolved()
        let reading = try checkedReading()
        let index = try activeIndex(in: snapshot)
        var session = snapshot.sessions[index]
        guard session.id == id else {
            throw FocusDeskError.invalid(L10n.text("当前事项已切换，请重新编辑。", "The active task changed. Edit it again."))
        }
        try edit(&session)
        guard session != snapshot.sessions[index] else { return }
        session.updatedAt = reading.wall
        session.isEdited = true
        var next = snapshot
        next.sessions[index] = session
        try commit(next, at: reading)
    }

    /// 已归档分类保留原归属，新选择只接受可用分类。
    private func validateEditedCategory(_ id: UUID?, keeping original: UUID?) throws {
        guard let id, id != original else { return }
        guard snapshot.categories.contains(where: { $0.id == id && !$0.isArchived }) else {
            throw FocusDeskError.invalid(L10n.text("所选分类已不可用，请重新选择。", "This category is no longer available. Choose another."))
        }
    }

    private func sessionIndex(matching expected: SessionRecord) throws -> Int {
        guard let index = snapshot.sessions.firstIndex(where: { $0.id == expected.id }) else {
            throw FocusDeskError.invalid(L10n.text("记录已不存在。", "This record no longer exists."))
        }
        guard snapshot.sessions[index] == expected else {
            throw FocusDeskError.invalid(L10n.text("记录已更改，请重新载入后再操作。", "This session changed. Reload it before continuing."))
        }
        return index
    }

    func saveSession(expected: SessionRecord?, draft: SessionDraft) throws {
        try requireResolved()
        let reading = try checkedReading()
        let index = try expected.map { try sessionIndex(matching: $0) }
        guard expected?.status != .running else { throw FocusDeskError.invalid(L10n.text("请先暂停，再修改专注片段。", "Pause before editing focus intervals.")) }
        let title = try validateTitle(draft.title)
        try validateEditedCategory(draft.categoryID, keeping: expected?.categoryID)
        guard !draft.ranges.isEmpty || expected != nil else { throw FocusDeskError.invalid(L10n.text("补记至少需要一个专注片段。", "Add at least one focus interval.")) }
        for range in draft.ranges {
            guard range.start < range.end else { throw FocusDeskError.invalid(L10n.text("结束时间必须晚于开始时间。", "The end time must be later than the start time.")) }
            guard range.end <= reading.wall else { throw FocusDeskError.invalid(L10n.text("不能记录未来的时间。", "You can’t log time in the future.")) }
        }
        let sessionID = expected?.id ?? UUID()
        let original = Dictionary(uniqueKeysWithValues: (expected?.segments ?? []).map { ($0.id, $0) })
        let segments = draft.ranges.sorted { $0.start < $1.start }.map { range -> SegmentRecord in
            guard var segment = original[range.id] else {
                return SegmentRecord(id: range.id, sessionID: sessionID, startedAt: range.start,
                                     endedAt: range.end, source: .manual, isEdited: expected != nil)
            }
            if segment.startedAt != range.start || segment.endedAt != range.end {
                segment.startedAt = range.start
                segment.endedAt = range.end
                segment.isEdited = true
            }
            return segment
        }
        var edited = expected ?? SessionRecord(id: sessionID, title: title, categoryID: draft.categoryID,
            status: .ended, createdAt: segments.first?.startedAt ?? reading.wall, updatedAt: reading.wall, source: .manual)
        edited.title = title
        edited.categoryID = draft.categoryID
        edited.note = draft.note
        if segments != edited.segments {
            edited.segments = segments
            if edited.status == .ended { edited.endedAt = segments.last?.endedAt ?? reading.wall }
        }
        guard edited != expected else { return }
        edited.updatedAt = reading.wall
        edited.isEdited = expected != nil
        var next = snapshot
        if let index { next.sessions[index] = edited }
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

    func deleteSession(expected: SessionRecord) throws {
        try requireResolved()
        let index = try sessionIndex(matching: expected)
        guard expected.status != .running else { throw FocusDeskError.invalid(L10n.text("请先暂停，再删除当前记录。", "Pause before deleting this session.")) }
        var next = snapshot
        next.sessions.remove(at: index)
        next.hiddenRecentSessionIDs.remove(expected.id)
        if next.recovery?.sessionID == expected.id { next.recovery = nil }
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
