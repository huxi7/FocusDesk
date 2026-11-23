/**
 * [INPUT]: 依赖 PreviewWorkspace、SessionIdentityFields、真实计划页、时间轴、编辑弹层、DayBoundary、CategoryLabel、OverviewPreview、ReminderPreview 与 FeedbackPreview。
 * [OUTPUT]: 提供开发版界面预览；切换内容、宽度、外观并打开真实表单。分类颜色区列出示例分类与未分类的色点。
 *           概览区装入真实概览内容，可切换有记录与两种空状态。
 *           主动提醒、达成庆祝与日结束仪式各占一区，复用真实内容并提供真实宿主试播。
 * [POS]: 工作台内的组件验收页；区块按需载入，所有操作只提交到隔离示例工作区。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

struct InterfacePreviewView: View {
    var onPresentationChange: (Bool) -> Void = { _ in }
    @ViewState private var workspace: PreviewWorkspace?
    @ViewState private var scenario: PreviewScenario = .standard
    @ViewState private var compact = false
    @ViewState private var appearance: PreviewAppearance = .system
    @ViewState private var error: String?
    @ViewState private var presenting = false

    init(initialScenario: PreviewScenario = .standard, initialCompact: Bool = false,
         initialAppearance: PreviewAppearance = .system,
         onPresentationChange: @escaping (Bool) -> Void = { _ in }) {
        _scenario = ViewState(initialValue: initialScenario)
        _compact = ViewState(initialValue: initialCompact)
        _appearance = ViewState(initialValue: initialAppearance)
        self.onPresentationChange = onPresentationChange
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                    Text("界面预览").font(.title2.weight(.semibold))
                    Text("示例数据 · 改动只在本页生效")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: FocusDesign.Space.group) { controls }
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) { controls }
                }
                .disabled(presenting)
                if let workspace {
                    PreviewGallery(workspace: workspace, onPresentationChange: { value in
                        presenting = value
                        onPresentationChange(value)
                    })
                    .id(workspace.id)
                    .frame(maxWidth: compact ? 440 : FocusDesign.pageWidth)
                } else if let error {
                    ContentUnavailableView("预览暂不可用", systemImage: "exclamationmark.triangle", description: Text(error))
                    Button("重新载入", action: reload)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: FocusDesign.pageWidth, alignment: .leading)
            .padding(FocusDesign.Space.page)
            .frame(maxWidth: .infinity)
        }
        .preferredColorScheme(appearance.scheme)
        .accessibilityIdentifier("preview.content")
        .task { if workspace == nil { reload() } }
        .onChange(of: scenario) { _, _ in reload() }
        .onDisappear { onPresentationChange(false) }
    }

    @ViewBuilder private var controls: some View {
        Picker("内容", selection: $scenario) {
            ForEach(PreviewScenario.allCases) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.menu).fixedSize()
        Picker("布局", selection: $compact) {
            Text("常规").tag(false)
            Text("紧凑").tag(true)
        }.pickerStyle(.segmented).fixedSize()
        Picker("外观", selection: $appearance) {
            ForEach(PreviewAppearance.allCases) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.menu).fixedSize()
        Button("重置示例", systemImage: "arrow.counterclockwise", action: reload)
            .accessibilityIdentifier("preview.reset")
    }

    private func reload() {
        guard !presenting else { return }
        do {
            workspace = try PreviewWorkspace(scenario: scenario)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

enum PreviewAppearance: String, CaseIterable, Identifiable {
    case system = "跟随系统", light = "浅色", dark = "深色"
    var id: Self { self }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

private enum PreviewEditor: Identifiable {
    case manual, session(SessionRecord), note(SessionRecord)
    var id: String {
        switch self {
        case .manual: "manual"
        case .session(let record): "session.\(record.id)"
        case .note(let record): "note.\(record.id)"
        }
    }
}

private struct PreviewGallery: View {
    @Bindable var workspace: PreviewWorkspace
    var onPresentationChange: (Bool) -> Void
    @ViewState private var editor: PreviewEditor?
    @ViewState private var selectedSessionID: UUID?
    @ViewState private var fieldTitle = "每周专题复习"
    @ViewState private var fieldCategory: UUID?
    @ViewState private var fieldEnabled = true
    @ViewState private var fieldNote = "整理笔记，下次继续。"

    private var presenting: Bool { workspace.navigation.isPresentingEditor || editor != nil }
    private var sampleSession: SessionRecord? {
        workspace.controller.snapshot.sessions.first { $0.id == selectedSessionID }
            ?? workspace.controller.snapshot.sessions.last
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: FocusDesign.Space.section) {
            section("计划") {
                PlanView(controller: workspace.controller, plan: workspace.plan, navigation: workspace.navigation)
                    .frame(height: 370).padding(FocusDesign.Space.control)
                    .overlay { RoundedRectangle(cornerRadius: FocusDesign.cornerRadius).strokeBorder(.separator) }
            }
            section("概览") { OverviewPreview(workspace: workspace) }
            section("当天时间轴") {
                ReviewDayTimeline(snapshot: workspace.controller.snapshot, date: workspace.referenceDate, filter: .all,
                                  now: workspace.controller.now, selectedSessionID: selectedSessionID,
                                  isRecovering: false, select: { selectedSessionID = $0 },
                                  edit: { editor = .session($0) }, delete: { _ in })
                    .frame(height: 280)
                    .overlay { RoundedRectangle(cornerRadius: FocusDesign.cornerRadius).strokeBorder(.separator) }
            }
            section("分类颜色") {
                FocusSurface {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading,
                              spacing: FocusDesign.Space.row) {
                        ForEach(workspace.controller.snapshot.categories) { category in
                            CategoryLabel(category.name, token: category.colorToken).lineLimit(1)
                        }
                        CategoryLabel(categoryID: nil, in: workspace.controller.snapshot)
                    }
                    .font(FocusDesign.detail)
                }
                .accessibilityIdentifier("preview.categoryColors")
            }
            ReminderPreview(workspace: workspace)
            FeedbackPreview(workspace: workspace)
            section("字段与输入") {
                FocusSurface {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                        SessionIdentityFields(title: $fieldTitle, categoryID: $fieldCategory,
                                              categories: workspace.controller.snapshot.categories,
                                              initiallyFocused: false, titleIdentifier: "preview.title")
                        Divider()
                        EditorToggle(title: "启用备注", isOn: $fieldEnabled, identifier: "preview.enabled")
                    }
                }
                NoteInput(text: $fieldNote, identifier: "preview.note", height: FocusDesign.noteInputHeight)
                    .disabled(!fieldEnabled)
            }
            section("编辑与反馈") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading,
                          spacing: FocusDesign.Space.row) {
                    Button("每日目标") { workspace.navigation.showGoalEditor() }
                        .accessibilityIdentifier("preview.editGoal")
                    Button("添加倒计时") { workspace.navigation.addCountdown(in: workspace.controller.snapshot, now: workspace.controller.now) }
                        .accessibilityIdentifier("preview.addCountdown")
                    Button("补记专注") { editor = .manual }
                        .accessibilityIdentifier("preview.addRecord")
                    Button("编辑记录") { if let sampleSession { editor = .session(sampleSession) } }
                        .disabled(sampleSession == nil)
                    Button("编辑备注") { if let sampleSession { editor = .note(sampleSession) } }
                        .disabled(sampleSession == nil)
                    Button(workspace.controller.errorMessage == nil ? "显示错误反馈" : "收起错误反馈") {
                        workspace.controller.errorMessage = workspace.controller.errorMessage == nil ? "保存失败。当前输入已保留，请重试。" : nil
                    }
                }.buttonStyle(.bordered)
                if workspace.controller.errorMessage != nil { ControllerErrorNotice(controller: workspace.controller) }
            }
        }
        .sheet(item: Binding(get: { workspace.navigation.planEditor }, set: { workspace.navigation.planEditor = $0 })) { target in
            switch target {
            case .dailyGoal: DailyGoalEditor(controller: workspace.controller, plan: workspace.plan)
            case .countdown(let record): CountdownEditor(controller: workspace.controller, plan: workspace.plan, record: record)
            }
        }
        .sheet(item: $editor) { target in
            switch target {
            case .manual:
                SessionEditor(controller: workspace.controller, target: .manual(on: workspace.referenceDate, now: workspace.controller.now,
                    boundary: DayBoundary(workspace.controller.snapshot)))
            case .session(let record):
                SessionEditor(controller: workspace.controller, target: SessionEditorTarget(session: record))
            case .note(let record):
                NoteEditor(controller: workspace.controller, session: record)
            }
        }
        .onChange(of: presenting, initial: true) { _, value in onPresentationChange(value) }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            Text(title).font(FocusDesign.sectionTitle)
            content()
        }
    }

}
