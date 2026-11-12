/**
 * [INPUT]: 依赖 CategoryColor 的映射、真实时间轴与浮窗目标卡、AppKit 离屏渲染和隔离测试快照。
 * [OUTPUT]: 验证令牌映射、按分类 ID 取令牌，以及渲染结果中每种分类色的色点数量。
 * [POS]: 色点没有原生视图，本文件从位图识别圆形色块；WorkbenchRenderingTests 负责整页截图。
 *        设置 FOCUSDESK_RENDER_DIR 时另存 PNG，用于人工比对浅深色。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import Testing
@testable import FocusDesk

@Suite("分类颜色渲染", .serialized)
@MainActor
struct CategoryColorRenderingTests {
    // MARK: - 令牌映射

    @Test("十个令牌各有独立颜色，nil 与未知令牌回落系统灰")
    func colorMapping() {
        #expect(CategoryPalette.tokens.count == 10)
        let expected: [String: Color] = [
            "blue": .blue, "purple": .purple, "pink": .pink, "red": .red, "orange": .orange,
            "yellow": .yellow, "green": .green, "teal": .teal, "indigo": .indigo, "brown": .brown
        ]
        for token in CategoryPalette.tokens {
            #expect(CategoryColor.color(for: token) == expected[token], "令牌 \(token) 映射到同名系统色")
            #expect(CategoryColor.color(for: token) == CategoryColor.color(for: token), "同一令牌的结果稳定")
            #expect(CategoryColor.color(for: token) != .secondary)
        }
        for scheme in [ColorScheme.light, .dark] {
            let resolved = Set(CategoryPalette.tokens.map { components(of: $0, scheme: scheme).map { Int($0 * 255) } })
            #expect(resolved.count == CategoryPalette.tokens.count, "十个令牌在同一外观下互不相同")
        }
        for token in [nil, "magenta", "", "Blue", CategoryPalette.fallback] as [String?] {
            #expect(CategoryColor.color(for: token) == .secondary)
        }
    }

    @Test("按分类 ID 取令牌：已分类取令牌，未分配、未分类与失效 ID 取 nil")
    func tokenLookup() {
        let now = testDate("2026-11-05T12:00:00Z")
        let colored = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "purple")
        var archived = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, colorToken: "green")
        archived.isArchived = true
        let unassigned = CategoryRecord(name: "开发", createdAt: now, updatedAt: now)
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.categories = [colored, archived, unassigned]
        #expect(CategoryColor.token(for: colored.id, in: snapshot) == "purple")
        #expect(CategoryColor.token(for: archived.id, in: snapshot) == "green", "归档分类保留颜色")
        #expect(CategoryColor.token(for: unassigned.id, in: snapshot) == nil)
        #expect(CategoryColor.token(for: nil, in: snapshot) == nil)
        #expect(CategoryColor.token(for: UUID(), in: snapshot) == nil)
    }

    @Test("色点图像与布局色点同尺寸，并保留原色")
    func dotImageKeepsColor() async throws {
        for scheme in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = scheme
            let image = CategoryColor.dotImage(for: "orange", in: environment)
            let bitmap = try await render(image.padding(FocusDesign.Space.row), size: NSSize(width: 40, height: 40),
                                          scheme: scheme, name: "dot-image")
            #expect(bitmap.dots(tokens: ["orange"], scheme: scheme) == ["orange": 1])
        }
    }

    // MARK: - 记录页时间轴

    @Test("时间轴每个片段行与无片段记录各带一个所属分类的色点", arguments: [ColorScheme.light, .dark])
    func timelineDots(scheme: ColorScheme) async throws {
        let fixture = timelineFixture()
        func timeline(_ filter: ReviewFilter) -> some View {
            ReviewDayTimeline(snapshot: fixture.snapshot, date: fixture.now, filter: filter, now: fixture.now,
                              selectedSessionID: fixture.snapshot.sessions.first?.id, isRecovering: false,
                              select: { _ in }, edit: { _ in }, delete: { _ in })
        }
        let tokens = ["purple", "green", "orange"]
        let all = try await render(timeline(.all), size: NSSize(width: 280, height: 560), scheme: scheme, name: "timeline")
        // 数学两段、英语一段加一条无片段记录；未分类为系统灰，不计入彩色色点。
        #expect(all.dots(tokens: tokens, scheme: scheme) == ["purple": 2, "green": 2])
        let english = try await render(timeline(.category(fixture.english)), size: NSSize(width: 280, height: 560),
                                       scheme: scheme, name: "timeline-english")
        #expect(english.dots(tokens: tokens, scheme: scheme) == ["green": 2])
        let none = try await render(timeline(.uncategorized), size: NSSize(width: 280, height: 560),
                                    scheme: scheme, name: "timeline-uncategorized")
        #expect(none.dots(tokens: tokens, scheme: scheme).isEmpty)
    }

    // MARK: - 浮窗今日目标卡

    @Test("今日目标卡为范围内每个分类显示一个色点，全部分类不显示", arguments: [ColorScheme.light, .dark])
    func goalPanelDots(scheme: ColorScheme) async throws {
        let now = testDate("2026-11-05T12:00:00Z")
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "purple")
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, colorToken: "green")
        let coding = CategoryRecord(name: "开发", createdAt: now, updatedAt: now, colorToken: "orange")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.categories = [math, english, coding]
        snapshot.sessions = [endedSession(start: now.addingTimeInterval(-3600), end: now.addingTimeInterval(-1800),
                                          categoryID: math.id)]
        let tokens = ["purple", "green", "orange"]
        let width = 360 - 2 * FocusDesign.PanelSpace.edge
        func panel(_ goal: DailyGoal, categories: [CategoryRecord] = [math, english, coding]) throws -> some View {
            var value = snapshot
            value.categories = categories
            value.dailyGoal = goal
            let controller = try SessionController(store: MemorySessionStore(snapshot: value), clock: TestClock(now: now))
            return TodayGoalPanel(controller: controller, editGoal: {}, openToday: {})
                .frame(width: width).padding(FocusDesign.PanelSpace.edge)
        }
        let size = NSSize(width: 360, height: 150)
        let scoped = try await render(try panel(DailyGoal(categoryIDs: [math.id, english.id])),
                                      size: size, scheme: scheme, name: "goal-scoped")
        #expect(scoped.dots(tokens: tokens, scheme: scheme) == ["purple": 1, "green": 1])
        let single = try await render(try panel(DailyGoal(categoryIDs: [coding.id])),
                                      size: size, scheme: scheme, name: "goal-single")
        #expect(single.dots(tokens: tokens, scheme: scheme) == ["orange": 1])
        let everything = try await render(try panel(DailyGoal()), size: size, scheme: scheme, name: "goal-all")
        #expect(everything.dots(tokens: tokens, scheme: scheme).isEmpty)

        // 长分类名在 360 点浮窗内换行，目标卡不超出正文宽度。
        var long = [math, english, coding]
        long[0].name = "课程学习与每周专题复习以及期末阶段的综合训练"
        long[1].name = "大学英语四级阅读听力与写作专项"
        let host = NSHostingView(rootView: try panel(DailyGoal(categoryIDs: long.map(\.id)), categories: long))
        #expect(host.fittingSize.width <= 360 + 0.5)
        let wrapped = try await render(try panel(DailyGoal(categoryIDs: long.map(\.id)), categories: long),
                                       size: size, scheme: scheme, name: "goal-long")
        #expect(wrapped.dots(tokens: tokens, scheme: scheme)["purple"] == 1, "首个分类的色点始终可见")
    }

    // MARK: - 分类选择与计划页

    @Test("分类选择按钮的当前值带一个色点", arguments: [ColorScheme.light, .dark])
    func pickerShowsSelectedDot(scheme: ColorScheme) async throws {
        let now = testDate("2026-11-05T12:00:00Z")
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "purple")
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, colorToken: "green")
        let tokens = ["purple", "green", "orange"]
        func picker(_ selection: UUID?) -> some View {
            CategoryPicker(selection: .constant(selection), categories: [math, english])
                .fixedSize().padding(FocusDesign.Space.row)
        }
        let size = NSSize(width: 200, height: 60)
        let selected = try await render(picker(english.id), size: size, scheme: scheme, name: "picker-selected")
        #expect(selected.dots(tokens: tokens, scheme: scheme) == ["green": 1])
        let none = try await render(picker(nil), size: size, scheme: scheme, name: "picker-uncategorized")
        #expect(none.dots(tokens: tokens, scheme: scheme).isEmpty, "未分类只显示系统灰")
    }

    @Test("计划页目标摘要、目标编辑与预览示例按分类显示色点")
    func planAndPreviewDots() async throws {
        let workspace = try PreviewWorkspace()
        let tokens = ["blue", "purple", "green"]
        // 示例目标统计数学与英语；倒计时列表不含分类。
        let plan = PlanView(controller: workspace.controller, plan: workspace.plan, navigation: workspace.navigation)
        let page = try await render(plan, size: NSSize(width: 620, height: 420), scheme: .light, name: "plan")
        #expect(page.dots(tokens: tokens, scheme: .light) == ["blue": 1, "purple": 1])
        // 指定分类时，三个未归档分类各有一个勾选项。
        let editor = DailyGoalEditor(controller: workspace.controller, plan: workspace.plan)
        let sheet = try await render(editor, size: NSSize(width: FocusDesign.editorWidth, height: 540),
                                     scheme: .dark, name: "goal-editor")
        #expect(sheet.dots(tokens: tokens, scheme: .dark) == ["blue": 1, "purple": 1, "green": 1])
        // 示例当天有数学与英语各一个片段。
        let timeline = ReviewDayTimeline(snapshot: workspace.controller.snapshot, date: workspace.referenceDate,
                                         filter: .all, now: workspace.controller.now, selectedSessionID: nil,
                                         isRecovering: false, select: { _ in }, edit: { _ in }, delete: { _ in })
        let day = try await render(timeline, size: NSSize(width: 280, height: 280), scheme: .light, name: "preview-timeline")
        #expect(day.dots(tokens: tokens, scheme: .light) == ["blue": 1, "purple": 1])
    }

    @Test("概览分配区的分类行与事项行使用同一分类色", arguments: [ColorScheme.light, .dark])
    func distributionDots(scheme: ColorScheme) async throws {
        let fixture = timelineFixture()
        let summary = ReviewSummary(snapshot: fixture.snapshot, period: .recent, filter: .all, now: fixture.now)
        let insights = ReviewInsights(snapshot: fixture.snapshot, summary: summary, filter: .all, now: fixture.now)
        let distribution = ReviewDistribution(summary: summary, insights: insights, snapshot: fixture.snapshot,
                                              select: { _, _ in })
            .groupBoxStyle(FocusGroupBoxStyle()).padding(FocusDesign.Space.page)
        let bitmap = try await render(distribution, size: NSSize(width: 520, height: 520), scheme: scheme, name: "distribution")
        // 数学与英语各有一个分类行和一个聚合事项行。
        #expect(bitmap.dots(tokens: ["purple", "green", "orange"], scheme: scheme) == ["purple": 2, "green": 2])
    }

    // MARK: - 样本

    private func timelineFixture() -> (snapshot: WorkspaceSnapshot, now: Date, english: UUID) {
        let now = testDate("2026-11-05T12:00:00Z")
        let math = CategoryRecord(name: "数学", createdAt: now, updatedAt: now, colorToken: "purple")
        let english = CategoryRecord(name: "英语", createdAt: now, updatedAt: now, colorToken: "green")
        var snapshot = WorkspaceSnapshot.empty(now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        snapshot.categories = [math, english]
        var twoSegments = endedSession(title: "极限与连续", start: now.addingTimeInterval(-14_400),
                                       end: now.addingTimeInterval(-12_600), categoryID: math.id)
        twoSegments.segments.append(SegmentRecord(sessionID: twoSegments.id, startedAt: now.addingTimeInterval(-10_800),
                                                  endedAt: now.addingTimeInterval(-9_000)))
        let unsegmented = SessionRecord(title: "听力补记", categoryID: english.id, status: .ended,
                                        createdAt: now.addingTimeInterval(-600), endedAt: now.addingTimeInterval(-600),
                                        updatedAt: now.addingTimeInterval(-600))
        snapshot.sessions = [
            twoSegments,
            endedSession(title: "单词与阅读", start: now.addingTimeInterval(-7_200), end: now.addingTimeInterval(-5_400),
                         categoryID: english.id),
            endedSession(title: "整理书桌", start: now.addingTimeInterval(-3_600), end: now.addingTimeInterval(-2_700)),
            unsegmented
        ]
        return (snapshot, now, english.id)
    }

    // MARK: - 离屏渲染与色点识别

    private func components(of token: String, scheme: ColorScheme) -> [Double] {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let resolved = CategoryColor.color(for: token).resolve(in: environment)
        return [Double(resolved.red), Double(resolved.green), Double(resolved.blue)]
    }

    /// 离屏窗口自报为活动窗口，原生控件按活动外观绘制着色；窗口不上屏。
    private final class ActiveWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    /// sRGB 位图。色点识别只读取像素，不依赖视图层级。
    private struct Bitmap {
        let width: Int
        let height: Int
        let scale: Double
        let pixels: [UInt8]
        let reference: (String, ColorScheme) -> [Double]

        /// 返回每个令牌对应的圆形色块数量；数量为零的令牌不出现。
        @MainActor func dots(tokens: [String], scheme: ColorScheme) -> [String: Int] {
            let diameter = Double(CategoryDot(token: nil).diameter) * scale
            var visited = [Bool](repeating: false, count: width * height)
            var counts: [String: Int] = [:]
            func chromatic(_ index: Int) -> Bool {
                let r = Int(pixels[index * 4]), g = Int(pixels[index * 4 + 1]), b = Int(pixels[index * 4 + 2])
                return max(r, g, b) - min(r, g, b) > 60
            }
            for start in 0..<(width * height) where !visited[start] && chromatic(start) {
                var stack = [start], members: [Int] = []
                visited[start] = true
                while let index = stack.popLast() {
                    members.append(index)
                    let x = index % width, y = index / width
                    for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                    where nx >= 0 && nx < width && ny >= 0 && ny < height {
                        let next = ny * width + nx
                        if !visited[next] && chromatic(next) { visited[next] = true; stack.append(next) }
                    }
                }
                let xs = members.map { $0 % width }, ys = members.map { $0 / width }
                let boxWidth = Double(xs.max()! - xs.min()! + 1), boxHeight = Double(ys.max()! - ys.min()! + 1)
                // 圆形色块：外接框接近色点直径，填充率接近 π/4。进度条与文字笔画被排除。
                guard abs(boxWidth - diameter) <= diameter * 0.35, abs(boxHeight - diameter) <= diameter * 0.35,
                      Double(members.count) / (boxWidth * boxHeight) > 0.6 else { continue }
                let mean = (0..<3).map { channel in
                    members.reduce(0.0) { $0 + Double(pixels[$1 * 4 + channel]) } / Double(members.count) / 255
                }
                let nearest = tokens.map { token -> (String, Double) in
                    let target = reference(token, scheme)
                    return (token, zip(mean, target).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot())
                }.min { $0.1 < $1.1 }
                if let nearest, nearest.1 < 0.2 { counts[nearest.0, default: 0] += 1 }
            }
            return counts
        }
    }

    private func render<Content: View>(_ content: Content, size: NSSize, scheme: ColorScheme, name: String) async throws -> Bitmap {
        _ = NSApplication.shared
        let appearance = try #require(NSAppearance(named: scheme == .light ? .aqua : .darkAqua))
        let window = ActiveWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        let controller = NSHostingController(rootView: content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme).environment(\.locale, Locale(identifier: "zh_CN")))
        window.contentViewController = controller
        window.setContentSize(size)
        let hosting = controller.view
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let representation = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        appearance.performAsCurrentDrawingAppearance {
            hosting.cacheDisplay(in: hosting.bounds, to: representation)
        }
        if let directory = ProcessInfo.processInfo.environment["FOCUSDESK_RENDER_DIR"] {
            let output = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try #require(representation.representation(using: .png, properties: [:]))
                .write(to: output.appendingPathComponent("category-color-\(name)-\(scheme == .light ? "light" : "dark").png"))
        }
        window.contentViewController = nil
        window.close()

        let image = try #require(representation.cgImage)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                                 bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return Bitmap(width: image.width, height: image.height, scale: Double(image.width) / Double(size.width),
                      pixels: pixels, reference: { [self] in components(of: $0, scheme: $1) })
    }
}
