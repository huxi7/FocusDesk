/**
 * [INPUT]: 依赖 Domain 的颜色令牌、快照编解码与旧版 JSON。
 * [OUTPUT]: 验证自动分配、回绕、合法性判断、顺序无关补色与 V4 备份导入。
 * [POS]: 纯 Domain 用例；除备份解码外不创建数据库。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Foundation
import Testing
@testable import FocusDesk

@Suite("分类颜色")
struct CategoryPaletteTests {
    @Test("新分类取第一个未被使用的令牌")
    func nextTokenSkipsUsed() {
        #expect(CategoryPalette.nextToken(existing: []) == "blue")
        #expect(CategoryPalette.nextToken(existing: ["blue"]) == "purple")
        #expect(CategoryPalette.nextToken(existing: ["purple"]) == "blue")
        #expect(CategoryPalette.nextToken(existing: ["blue", nil, "pink"]) == "purple")
    }

    @Test("令牌全部占用后按已用数量回绕")
    func nextTokenWraps() {
        let wrapped = CategoryPalette.nextToken(existing: CategoryPalette.tokens)
        #expect(CategoryPalette.tokens.contains(wrapped))
    }

    @Test("nil 合法，未知令牌非法")
    func validity() {
        #expect(CategoryPalette.isValid(nil))
        #expect(CategoryPalette.isValid("teal"))
        #expect(!CategoryPalette.isValid("magenta"))
        #expect(!CategoryPalette.isValid(""))
    }

    @Test("缺失颜色按创建顺序补齐，已有令牌不动")
    func assignMissingKeepsExisting() {
        let base = testDate("2026-11-02T12:00:00Z")
        var categories = [
            CategoryRecord(name: "甲", createdAt: base, updatedAt: base, colorToken: "green"),
            CategoryRecord(name: "乙", createdAt: base.addingTimeInterval(-100), updatedAt: base),
            CategoryRecord(name: "丙", createdAt: base.addingTimeInterval(100), updatedAt: base)
        ]
        CategoryPalette.assignMissing(&categories)
        #expect(categories[0].colorToken == "green")
        #expect(categories[1].colorToken == "blue")
        #expect(categories[2].colorToken == "purple")
    }

    @Test("V4 备份导入后按创建顺序补齐颜色")
    func legacyBackupGainsColors() throws {
        var snapshot = validSnapshot()
        snapshot.sessions = []
        // 数组顺序与创建顺序相反，用来确认补齐只看 createdAt。
        snapshot.categories = [
            CategoryRecord(name: "乙", createdAt: Date(timeIntervalSince1970: 1_700_000_100),
                           updatedAt: Date(timeIntervalSince1970: 1_700_000_100)),
            CategoryRecord(name: "甲", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                           updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        ]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let encoded = try #require(try JSONSerialization.jsonObject(with: try encoder.encode(snapshot)) as? [String: Any])
        var legacy = encoded
        legacy["schemaVersion"] = 4
        legacy.removeValue(forKey: "ritualState")
        let data = try JSONSerialization.data(withJSONObject: legacy, options: [.sortedKeys])

        let decoded = try SnapshotCodec.decode(data, now: snapshot.exportedAt)
        #expect(decoded.schemaVersion == WorkspaceSnapshot.currentVersion)
        #expect(decoded.categories.first { $0.name == "甲" }?.colorToken == "blue")
        #expect(decoded.categories.first { $0.name == "乙" }?.colorToken == "purple")
        #expect(decoded.ritualState == RitualState())
    }

    @Test("未知颜色令牌被完整校验拒绝")
    func unknownTokenIsRejected() throws {
        var snapshot = validSnapshot()
        snapshot.categories[0].colorToken = "magenta"
        #expect(throws: (any Error).self) { try SnapshotValidator.validate(snapshot, now: snapshot.exportedAt) }
    }
}
