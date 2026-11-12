/**
 * [INPUT]: 依赖 CategoryDraft、CategoryRows、CategoryUsage 与 SessionController 的分类动作；
 *          离屏渲染依赖 AppKit 与真实 CategoryView。
 * [OUTPUT]: 验证分类页的新建配色、归档与恢复、删除规则、改色、累计窗口、刷新凭据与导航入口。
 * [POS]: 分类页的行为验收。用例走视图调用的同一条路径：草稿提交、controller.perform 与行派生。
 *        CategoryTotalsTests 覆盖底层派生；这里只验证页面口径。渲染用例须显式启用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("分类页")
@MainActor
struct CategoryViewTests {
    private let now = testDate("2026-11-05T12:00:00Z")

    // MARK: - 新建与改色

    @Test("新建分类出现在列表，并领取预选的颜色令牌")
    func newCategoryAppearsWithColor() throws {
        let rig = try TestRig(now: now)
        var draft = CategoryDraft(newIn: rig.controller.snapshot)
        #expect(draft.isNew)
        #expect(!draft.canSave, "空名称不能保存")
        #expect(draft.colorToken == "blue", "预选色与自动分配的结果一致")
        draft.name = "  数学 "
        #expect(draft.save(with: rig.controller))

        var next = CategoryDraft(newIn: rig.controller.snapshot)
        #expect(next.colorToken == "purple", "已占用的颜色不再预选")
        next.name = "英语"
        next.colorToken = "teal"
        #expect(next.save(with: rig.controller))

        let rows = CategoryRows(snapshot: rig.controller.snapshot)
        #expect(rows.active.map(\.category.name) == ["数学", "英语"])
        #expect(rows.active.map(\.category.colorToken) == ["blue", "teal"])
        #expect(rows.archived.isEmpty)
        #expect(rig.controller.errorMessage == nil)
    }

    @Test("改色后行上的令牌变化，名称与标识不变")
    func recolorChangesRowToken() throws {
        let rig = try TestRig(now: now)
        try rig.controller.saveCategory(id: nil, name: "数学")
        let original = try #require(CategoryRows(snapshot: rig.controller.snapshot).active.first)
        #expect(original.category.colorToken == "blue")

        var draft = CategoryDraft(editing: original.category)
        #expect(!draft.isNew)
        draft.colorToken = "orange"
        #expect(draft.save(with: rig.controller))

        let updated = try #require(CategoryRows(snapshot: rig.controller.snapshot).active.first)
        #expect(updated.category.colorToken == "orange")
        #expect(updated.category.name == "数学")
        #expect(updated.id == original.id)
    }

    @Test("保存失败时错误可见，快照不变")
    func failedSaveKeepsSnapshot() throws {
        let rig = try TestRig(now: now)
        try rig.controller.saveCategory(id: nil, name: "数学")
        var draft = CategoryDraft(newIn: rig.controller.snapshot)
        draft.name = "数学"
        #expect(!draft.save(with: rig.controller), "同名分类被拒绝，弹层据此保持打开")
        #expect(rig.controller.errorMessage == "已有同名分类。")
        #expect(rig.controller.snapshot.categories.count == 1)
        #expect(draft.name == "数学", "草稿保留用户输入")
    }

    // MARK: - 归档与删除

    @Test("归档把行移入归档区，恢复后回到活动区")
    func archiveAndRestore() throws {
        let rig = try TestRig(now: now)
        try rig.controller.saveCategory(id: nil, name: "数学")
        try rig.controller.saveCategory(id: nil, name: "英语")
        let math = try #require(rig.controller.snapshot.categories.first { $0.name == "数学" })

        #expect(rig.controller.perform { try rig.controller.archiveCategory(id: math.id) })
        var rows = CategoryRows(snapshot: rig.controller.snapshot)
        #expect(rows.active.map(\.category.name) == ["英语"])
        #expect(rows.archived.map(\.category.name) == ["数学"])
        #expect(rows.archived.first?.category.colorToken == "blue", "归档保留颜色")

        #expect(rig.controller.perform { try rig.controller.archiveCategory(id: math.id) })
        rows = CategoryRows(snapshot: rig.controller.snapshot)
        #expect(rows.active.map(\.category.name) == ["数学", "英语"])
        #expect(rows.archived.isEmpty)
    }

    @Test("空分类提供删除，删除后从列表消失")
    func deleteEmptyCategory() throws {
        let rig = try TestRig(now: now)
        try rig.controller.saveCategory(id: nil, name: "数学")
        let row = try #require(CategoryRows(snapshot: rig.controller.snapshot).active.first)
        #expect(!row.hasRecords)

        #expect(rig.controller.perform { try rig.controller.deleteCategory(id: row.id) })
        let rows = CategoryRows(snapshot: rig.controller.snapshot)
        #expect(rows.active.isEmpty && rows.archived.isEmpty)
        #expect(rig.controller.errorMessage == nil)
    }

    @Test("有记录的分类不提供删除；强行删除失败且错误可见")
    func deleteCategoryWithRecordsShowsError() throws {
        let rig = try TestRig(now: now)
        try rig.controller.saveCategory(id: nil, name: "数学")
        let category = try #require(rig.controller.snapshot.categories.first)
        try rig.controller.start(title: "导数", categoryID: category.id)
        rig.clock.advance(600)
        try rig.controller.end()

        let row = try #require(CategoryRows(snapshot: rig.controller.snapshot).active.first)
        #expect(row.hasRecords, "行据此隐藏删除动作")
        #expect(!rig.controller.perform { try rig.controller.deleteCategory(id: category.id) })
        #expect(rig.controller.errorMessage == "该分类已有记录，只能归档。")
        #expect(CategoryRows(snapshot: rig.controller.snapshot).active.map(\.id) == [category.id])
    }

    // MARK: - 累计投入

    @Test("全部与近 30 天分别累计，近期窗口含今天共 30 个统计日")
    func usageSeparatesAllAndRecent() async throws {
        let snapshot = usageSample()
        let math = try #require(snapshot.categories.first { $0.name == "数学" })
        let english = try #require(snapshot.categories.first { $0.name == "英语" })

        let usage = await CategoryUsage.derive(snapshot: snapshot, now: now)
        #expect(usage == CategoryUsage(snapshot: snapshot, now: now), "后台派生与同步派生一致")
        #expect(usage.all[math.id] == 6_300)
        #expect(usage.recent[math.id] == 2_700, "第 30 个统计日计入，再早一天不计入")
        #expect(usage.all[english.id] == nil)

        let rows = CategoryRows(snapshot: snapshot, usage: usage)
        let mathRow = try #require(rows.active.first { $0.id == math.id })
        #expect(mathRow.total == 6_300 && mathRow.recent == 2_700 && mathRow.hasRecords)
        let englishRow = try #require(rows.active.first { $0.id == english.id })
        #expect(englishRow.total == 0 && englishRow.recent == 0 && !englishRow.hasRecords)
    }

    @Test("刷新凭据只在累计的输入变化时变化")
    func stampFollowsInputs() throws {
        let rig = try TestRig(now: now, dayStartHour: 0)
        try rig.controller.saveCategory(id: nil, name: "数学")
        let category = try #require(rig.controller.snapshot.categories.first)
        let idle = CategoryUsage.Stamp(snapshot: rig.controller.snapshot, now: now)
        #expect(idle == CategoryUsage.Stamp(snapshot: rig.controller.snapshot, now: now.addingTimeInterval(3_600)),
                "空闲时同一统计日内不重新派生")
        #expect(idle != CategoryUsage.Stamp(snapshot: rig.controller.snapshot, now: now.addingTimeInterval(86_400)),
                "统计日切换后近期窗口后移")

        try rig.controller.saveCategory(id: category.id, name: "高等数学", colorToken: "teal")
        #expect(idle == CategoryUsage.Stamp(snapshot: rig.controller.snapshot, now: now), "改名改色不影响累计")

        try rig.controller.start(title: "导数", categoryID: category.id)
        let running = CategoryUsage.Stamp(snapshot: rig.controller.snapshot, now: now)
        #expect(running != idle, "记录变化后重新派生")
        #expect(running == CategoryUsage.Stamp(snapshot: rig.controller.snapshot, now: now.addingTimeInterval(59)),
                "运行中同一分钟内不重新派生")
        #expect(running != CategoryUsage.Stamp(snapshot: rig.controller.snapshot, now: now.addingTimeInterval(60)),
                "运行中逐分钟重新派生")
    }

    // MARK: - 色点与导航

    @Test("每个颜色令牌都有独立的中文名称")
    func everyTokenHasName() {
        let names = CategoryPalette.tokens.map { CategoryColor.name(for: $0) }
        #expect(Set(names).count == CategoryPalette.tokens.count)
        #expect(!names.contains("灰色"))
        #expect(CategoryColor.name(for: nil) == "灰色")
        #expect(CategoryColor.name(for: "magenta") == "灰色")
    }

    @Test("分类页排在计划之后，编辑期间不能切走")
    func categoriesPageNavigation() {
        #expect(WorkbenchPage.categories.rawValue == "分类")
        let pages = WorkbenchPage.allCases
        #expect(pages.firstIndex(of: .categories) == pages.firstIndex(of: .plan).map { $0 + 1 })

        let navigation = WorkbenchNavigation()
        navigation.page = .categories
        #expect(navigation.page == .categories)
        navigation.isPagePresenting = true
        navigation.showSettings()
        #expect(navigation.page == .categories)
        #expect(navigation.notice != nil)
        navigation.isPagePresenting = false
        navigation.showSettings()
        #expect(navigation.page == .settings)
    }

    // MARK: - 离屏渲染

    @Test("分类页与编辑弹层的浅深色布局",
          .enabled(if: ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] != nil))
    func renderCategoryPage() async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        var snapshot = usageSample()
        snapshot.categories.append(CategoryRecord(name: "旧课程", createdAt: now, updatedAt: now,
                                                  isArchived: true, colorToken: "brown"))
        let controller = try SessionController(store: MemorySessionStore(snapshot: snapshot), clock: TestClock(now: now))
        let editing = try #require(snapshot.categories.first)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            let page = CategoryView(controller: controller, navigation: WorkbenchNavigation(), showArchived: true)
            try await render(page.frame(width: 640, height: 420), scheme: scheme,
                             to: output.appendingPathComponent("category-page-\(name).png"))
            let editor = CategoryRecordEditor(controller: controller, draft: CategoryDraft(editing: editing))
            try await render(editor, scheme: scheme, to: output.appendingPathComponent("category-editor-\(name).png"))
        }
        // 只剩归档项且展开区收起时，卡片内没有任何数据行；分隔线仍须铺满卡片。
        var archivedOnly = snapshot
        for index in archivedOnly.categories.indices { archivedOnly.categories[index].isArchived = true }
        let archived = try SessionController(store: MemorySessionStore(snapshot: archivedOnly), clock: TestClock(now: now))
        try await render(CategoryView(controller: archived, navigation: WorkbenchNavigation()).frame(width: 640, height: 240),
                         scheme: .light, to: output.appendingPathComponent("category-archived-only.png"))
        try await render(CategoryView(controller: archived, navigation: WorkbenchNavigation(), showArchived: true)
            .frame(width: 640, height: 420), scheme: .light, to: output.appendingPathComponent("category-archived-expanded.png"))
        try await render(CategoryView(controller: try TestRig(now: now).controller, navigation: WorkbenchNavigation())
            .frame(width: 640, height: 240), scheme: .light, to: output.appendingPathComponent("category-empty.png"))
    }

    private func render<Content: View>(_ content: Content, scheme: ColorScheme, to url: URL) async throws {
        let appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        let hosting = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme).environment(\.locale, Locale(identifier: "zh_CN")))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        // 等待后台派生与弹层高度测量落地。
        for _ in 0..<3 {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
            window.setContentSize(hosting.fittingSize)
        }
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.bounds.width > 0 && hosting.bounds.height > 0)
        let image = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: image)
        try #require(image.representation(using: .png, properties: [:])).write(to: url)
    }

    // MARK: - 样本

    /// 数学有三段记录：31 个统计日前 1 小时、第 30 个统计日 30 分钟、今天 15 分钟。英语没有记录。
    private func usageSample() -> WorkspaceSnapshot {
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.dayStartHour = 0
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "blue")
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, colorToken: "purple")
        snapshot.categories = [math, english]
        snapshot.sessions = [
            endedSession(title: "窗口外", start: testDate("2026-10-06T09:00:00Z"), end: testDate("2026-10-06T10:00:00Z"), categoryID: math.id),
            endedSession(title: "窗口首日", start: testDate("2026-10-07T09:00:00Z"), end: testDate("2026-10-07T09:30:00Z"), categoryID: math.id),
            endedSession(title: "今天", start: testDate("2026-11-05T09:00:00Z"), end: testDate("2026-11-05T09:15:00Z"), categoryID: math.id)
        ]
        return snapshot
    }
}
