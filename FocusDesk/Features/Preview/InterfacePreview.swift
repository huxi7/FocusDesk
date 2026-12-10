/**
 * [INPUT]: 依赖 PreviewWorkspace、MenuBarSettings、真实计划页、概览、时间轴、编辑表单与反馈试播组件。
 * [OUTPUT]: 提供工具栏分段与六个预览页。页内复用最近事项管理、真实表单、概览、设置与试播宿主。
 * [POS]: 工作台内的开发入口。只载入所选分区；内容、宽度、外观与内存工作区由各分区共用。
 *        切换分区回到页首。编辑弹层出现时锁定分区。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum PreviewSection: String, CaseIterable, Identifiable {
    case overview = "概览", plan = "计划", records = "记录"
    case settings = "设置", reminders = "提醒", feedback = "反馈"
    var id: Self { self }
}

struct InterfacePreviewView: View {
    var onPresentationChange: (Bool) -> Void = { _ in }
    @ViewState private var workspace: PreviewWorkspace?
    @ViewState private var scenario: PreviewScenario = .standard
    @ViewState private var compact = false
    @ViewState private var appearance: PreviewAppearance = .system
    @ViewState private var error: String?
    @ViewState private var presenting = false
    @ViewState private var section: PreviewSection

    init(initialScenario: PreviewScenario = .standard, initialCompact: Bool = false,
         initialAppearance: PreviewAppearance = .system, initialSection: PreviewSection = .overview,
         onPresentationChange: @escaping (Bool) -> Void = { _ in }) {
        _scenario = ViewState(initialValue: initialScenario)
        _compact = ViewState(initialValue: initialCompact)
        _appearance = ViewState(initialValue: initialAppearance)
        _section = ViewState(initialValue: initialSection)
        self.onPresentationChange = onPresentationChange
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
                        Text("示例数据 · 改动只在预览中生效")
                            .font(.callout).foregroundStyle(.secondary)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: FocusDesign.Space.group) { controls }
                            VStack(alignment: .leading, spacing: FocusDesign.Space.row) { controls }
                        }
                        .disabled(presenting)
                    }
                    .padding(.top, FocusDesign.Space.page)
                    .id("preview.top")
                    if let workspace {
                        PreviewGallery(workspace: workspace, previewSection: section, onPresentationChange: { value in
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
                .padding([.horizontal, .bottom], FocusDesign.Space.page)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("preview.content")
            .onChange(of: section) { _, _ in proxy.scrollTo("preview.top", anchor: .top) }
        }
        .toolbar {
            ToolbarItem(id: "preview.section", placement: .principal) {
                Picker("预览分区", selection: $section) {
                    ForEach(PreviewSection.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .disabled(presenting)
                .accessibilityIdentifier("preview.section")
            }
        }
        .preferredColorScheme(appearance.scheme)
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

private struct MenuBarSettingsPreview: View {
    @ViewState private var form: SettingsForm
    @ViewState private var paceLayout = PaceSettings.Layout.refined

    init(controller: SessionController) {
        _form = ViewState(initialValue: SettingsForm(controller: controller))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            Picker("配速界面", selection: $paceLayout) {
                ForEach(PaceSettings.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).fixedSize()
            .accessibilityIdentifier("preview.paceLayout")
            MenuBarSettings(form: form, showsPaceDetails: true, paceLayout: paceLayout)
        }
        .groupBoxStyle(FocusGroupBoxStyle())
    }
}

private struct PreviewGallery: View {
    @Bindable var workspace: PreviewWorkspace
    let previewSection: PreviewSection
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
        content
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

    @ViewBuilder private var content: some View {
        switch previewSection {
        case .overview: OverviewPreview(workspace: workspace)
        case .plan: planPreview
        case .records: recordsPreview
        case .settings: MenuBarSettingsPreview(controller: workspace.controller)
        case .reminders: ReminderPreview(workspace: workspace)
        case .feedback: FeedbackPreview(workspace: workspace)
        }
    }

    private var planPreview: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            HStack(spacing: FocusDesign.Space.row) {
                Button("每日目标") { workspace.navigation.showGoalEditor() }
                    .accessibilityIdentifier("preview.editGoal")
                Button("添加倒计时") { workspace.navigation.addCountdown(in: workspace.controller.snapshot, now: workspace.controller.now) }
                    .accessibilityIdentifier("preview.addCountdown")
            }.buttonStyle(.bordered)
            PlanView(controller: workspace.controller, plan: workspace.plan, navigation: workspace.navigation)
                .frame(height: 370).padding(FocusDesign.Space.control)
                .overlay { RoundedRectangle(cornerRadius: FocusDesign.cornerRadius).strokeBorder(.separator) }
        }
    }

    private var recordsPreview: some View {
        LazyVStack(alignment: .leading, spacing: FocusDesign.Space.section) {
            section("当天时间轴") {
                ReviewDayTimeline(snapshot: workspace.controller.snapshot, date: workspace.referenceDate, filter: .all,
                                  now: workspace.controller.now, selectedSessionID: selectedSessionID,
                                  isRecovering: false, select: { selectedSessionID = $0 },
                                  edit: { editor = .session($0) }, delete: { _ in })
                    .frame(height: 280)
                    .overlay { RoundedRectangle(cornerRadius: FocusDesign.cornerRadius).strokeBorder(.separator) }
            }
            RecentItemsView(controller: workspace.controller)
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
            section("编辑记录") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading,
                          spacing: FocusDesign.Space.row) {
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
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            Text(title).font(FocusDesign.sectionTitle)
            content()
        }
    }

}
