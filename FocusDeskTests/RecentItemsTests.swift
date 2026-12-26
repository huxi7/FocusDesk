/**
 * [INPUT]: 依赖工作区测试样本、SQLite、备份编解码和开工提醒引擎。
 * [OUTPUT]: 验证最近事项的聚合、移除、清空、撤销、重用与旧数据兼容。
 * [POS]: 覆盖菜单和工作台共用的数据入口，与真实用户数据隔离。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@MainActor
@Suite("最近事项")
struct RecentItemsTests {
    @Test("按分类和标题移除重复事项，完整保留历史；新记录重新出现")
    func removeAndReuse() throws {
        let rig = try TestRig()
        try rig.controller.saveCategory(id: nil, name: "学习")
        let category = try #require(rig.controller.snapshot.categories.first?.id)
        for id in [category, nil, category] {
            try rig.controller.start(title: "阅读", categoryID: id)
            rig.clock.advance(60)
            try rig.controller.end()
        }
        let before = rig.controller.snapshot
        let original = try #require(before.recentItems.first)
        #expect(before.recentItems.map(\.id.categoryID) == [category, nil])
        let removed = try rig.controller.removeRecentItems([original.id])
        #expect(removed == [before.sessions[0].id, before.sessions[2].id])
        #expect(rig.controller.snapshot.recentItems.map(\.id.categoryID) == [nil])
        #expect(rig.controller.snapshot.sessions == before.sessions)
        #expect(rig.controller.snapshot.categories == before.categories)
        try rig.controller.start(title: "阅读", categoryID: category)
        #expect(rig.controller.snapshot.recentItems.first?.id == original.id)
        rig.clock.advance(60)
        try rig.controller.end()
        let new = try #require(rig.controller.snapshot.sessions.last)
        try rig.controller.deleteSession(expected: new)
        #expect(rig.controller.snapshot.recentItems.map(\.id.categoryID) == [nil])
        try rig.controller.deleteSession(expected: before.sessions[0])
        #expect(!rig.controller.snapshot.hiddenRecentSessionIDs.contains(before.sessions[0].id))
        try rig.controller.undoRecentRemoval(removed)
        #expect(rig.controller.snapshot.recentItems.first?.id == original.id)
    }

    @Test("清空覆盖菜单八项以外的记录，撤销只恢复本次操作，失败不丢列表")
    func clearAndUndo() throws {
        let rig = try TestRig()
        for index in 1...10 {
            try rig.controller.start(title: "第 \(index) 项", categoryID: nil)
            rig.clock.advance(60)
            try rig.controller.end()
        }
        let items = rig.controller.snapshot.recentItems
        #expect(items.count == 10)
        #expect(items.prefix(RecentItem.menuLimit).last?.id.title == "第 3 项")
        _ = try rig.controller.removeRecentItems([items[0].id])
        let before = rig.controller.snapshot
        rig.store.failSaves = true
        #expect(throws: FocusDeskError.self) { _ = try rig.controller.removeRecentItems([items[1].id]) }
        #expect(rig.controller.snapshot == before)
        rig.store.failSaves = false
        let removed = try rig.controller.removeRecentItems(Set(items.map(\.id)))
        #expect(removed.count == 9)
        #expect(rig.controller.snapshot.recentItems.isEmpty)
        try rig.controller.undoRecentRemoval(removed)
        #expect(rig.controller.snapshot == before)
    }

    @Test("旧 SQLite 和旧备份默认可见，移除标记可重开及导出导入")
    func persistedVisibility() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Workspace.sqlite")
        let before = validSnapshot()
        try SQLiteSessionStore(url: url).save(before)
        try SQLiteTestAccess.execute("ALTER TABLE workspace DROP COLUMN hidden_recent_sessions", at: url)
        let store = try SQLiteSessionStore(url: url)
        #expect(try store.load() == before)
        let controller = try SessionController(store: store, clock: TestClock(now: before.exportedAt))
        _ = try controller.removeRecentItems(Set(before.recentItems.map(\.id)))
        let saved = controller.snapshot
        #expect(!saved.hiddenRecentSessionIDs.isEmpty)
        #expect(try SQLiteSessionStore(url: url).load() == saved)
        let data = try SnapshotCodec.encode(saved)
        #expect(try SnapshotCodec.decode(data, now: saved.exportedAt) == saved)
        var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "hiddenRecentSessionIDs")
        let decoded = try SnapshotCodec.decode(JSONSerialization.data(withJSONObject: legacy), now: saved.exportedAt)
        #expect(decoded == before)
    }

    @Test("开工提醒刷新已预填的移除项，用户输入仍保留")
    func reminderSuggestion() throws {
        var rig = ReminderEngineHarness(paused: false)
        let latest = endedSession(title: "旧项目", start: rig.now.addingTimeInterval(-40_000), end: rig.now.addingTimeInterval(-39_000))
        rig.snapshot.sessions = [latest]
        _ = rig.evaluate()
        let first = try #require(rig.advance(30 * 60).last?.panel)
        let state = StatusPanelState()
        state.present(first)
        let draft = state.prefillingStartTitle("")
        #expect(draft == latest.title)
        rig.snapshot.hiddenRecentSessionIDs = [latest.id]
        let cleared = try #require(rig.evaluate().panel)
        #expect(cleared.actions.isEmpty)
        state.present(cleared)
        #expect(state.prefillingStartTitle(draft) == "")
        rig.snapshot.hiddenRecentSessionIDs = []
        state.present(try #require(rig.evaluate().panel))
        #expect(state.prefillingStartTitle("") == latest.title)
        state.markStartTitleEdited()
        state.present(cleared)
        #expect(state.prefillingStartTitle("手写草稿") == "手写草稿")
    }

    @Test("菜单直达最近事项，工作台已有编辑时保留草稿")
    func menuNavigation() {
        let navigation = WorkbenchNavigation()
        navigation.page = .categories
        navigation.isPagePresenting = true
        navigation.showRecentItems()
        #expect(navigation.categorySection == .categories)
        #expect(navigation.notice != nil)
        navigation.isPagePresenting = false
        navigation.showSettings()
        navigation.showRecentItems()
        #expect(navigation.page == .categories)
        #expect(navigation.categorySection == .recentItems)
    }
}
