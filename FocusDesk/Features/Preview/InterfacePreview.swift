/**
 * [INPUT]: 依赖 AppLanguage、L10n、PreviewWorkspace、MenuBarSettings、AppPreferencesCard 与 AboutSettingsCard。
 *          复用暂停目标行、计划页、概览、时间轴、编辑表单与反馈试播组件。
 *          ToolbarSegments 显示预览分区。
 * [OUTPUT]: 提供工具栏分段与六个预览页。记录区用旧副本展示编辑冲突与重载。
 * [POS]: 工作台内的开发入口。只载入所选分区；内容、宽度、外观与内存工作区由各分区共用。
 *        切换分区回到页首。编辑弹层出现时锁定分区。应用语言改变时重建示例。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import SwiftUI

enum PreviewSection: CaseIterable, Identifiable {
    case overview, plan, records, settings, reminders, feedback
    var id: Self { self }

    var title: String {
        switch self {
        case .overview: L10n.text("概览", "Overview")
        case .plan: L10n.text("计划", "Plan")
        case .records: L10n.text("记录", "Records")
        case .settings: L10n.text("设置", "Settings")
        case .reminders: L10n.text("提醒", "Alerts")
        case .feedback: L10n.text("反馈", "Feedback")
        }
    }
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
                        Text(section == .settings
                             ? L10n.text("设置仅用于预览 · 复制邮箱会写入剪贴板", "Preview settings only · Copy writes the email address to your clipboard")
                             : L10n.text("示例数据 · 改动只在预览中生效", "Sample data · Changes stay in the preview"))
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
                        ContentUnavailableView(L10n.text("预览暂不可用", "Preview unavailable"),
                                               systemImage: "exclamationmark.triangle", description: Text(error))
                        Button(L10n.text("重新载入", "Reload"), action: reload)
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
            ToolbarSegments(id: "preview.section", label: L10n.text("预览分区", "Preview section"),
                            selection: $section, title: \.title, disabled: presenting)
        }
        .preferredColorScheme(appearance.scheme)
        .task { if workspace == nil { reload() } }
        .onChange(of: scenario) { _, _ in reload() }
        .onChange(of: AppLanguage.current) { _, _ in reload() }
        .onDisappear { onPresentationChange(false) }
    }

    @ViewBuilder private var controls: some View {
        Picker(L10n.text("内容", "Sample"), selection: $scenario) {
            ForEach(PreviewScenario.allCases) { Text($0.title).tag($0) }
        }.pickerStyle(.menu).fixedSize()
        Picker(L10n.text("布局", "Layout"), selection: $compact) {
            Text(L10n.text("常规", "Regular")).tag(false)
            Text(L10n.text("紧凑", "Compact")).tag(true)
        }.pickerStyle(.segmented).fixedSize()
        Picker(L10n.text("外观", "Appearance"), selection: $appearance) {
            ForEach(PreviewAppearance.allCases) { Text($0.title).tag($0) }
        }.pickerStyle(.menu).fixedSize()
        Button(L10n.text("重置示例", "Reset sample"), systemImage: "arrow.counterclockwise", action: reload)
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

enum PreviewAppearance: CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }

    var title: String {
        switch self {
        case .system: L10n.text("跟随系统", "System")
        case .light: L10n.text("浅色", "Light")
        case .dark: L10n.text("深色", "Dark")
        }
    }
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

private struct DisplaySettingsPreview: View {
    @ViewState private var form: SettingsForm

    init(controller: SessionController) {
        _form = ViewState(initialValue: SettingsForm(controller: controller))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
            AppPreferencesCard(form: form)
            MenuBarSettings(form: form, showsPaceDetails: true)
            AboutSettingsCard()
        }
        .groupBoxStyle(FocusGroupBoxStyle())
    }
}

private struct PreviewGallery: View {
    @Bindable var workspace: PreviewWorkspace
    let previewSection: PreviewSection
    var onPresentationChange: (Bool) -> Void
    @ViewState private var editor: PreviewEditor?
    @ViewState private var showingPause = false
    @ViewState private var selectedSessionID: UUID?
    @ViewState private var fieldTitle = L10n.text("每周专题复习", "Weekly review")
    @ViewState private var fieldCategory: UUID?
    @ViewState private var fieldEnabled = true
    @ViewState private var fieldNote = L10n.text("整理笔记，下次继续。", "Organize notes and pick up here next time.")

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
        case .settings: DisplaySettingsPreview(controller: workspace.controller)
        case .reminders: ReminderPreview(workspace: workspace)
        case .feedback: FeedbackPreview(workspace: workspace)
        }
    }

    private var planPreview: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            HStack(spacing: FocusDesign.Space.row) {
                Button(L10n.text("每日目标", "Daily goal")) { workspace.navigation.showGoalEditor() }
                    .accessibilityIdentifier("preview.editGoal")
                Button(L10n.text("添加倒计时", "Add countdown")) {
                    workspace.navigation.addCountdown(in: workspace.controller.snapshot, now: workspace.controller.now)
                }
                .accessibilityIdentifier("preview.addCountdown")
                Button(L10n.text("暂停时的目标", "Paused goal")) {
                    showingPause = ReminderPreview.prepare(workspace.controller, for: .pause)
                }
                .accessibilityIdentifier("preview.pausedGoal")
                .popover(isPresented: $showingPause) {
                    TodayGoalPanel(controller: workspace.controller, editGoal: {
                        showingPause = false
                        workspace.navigation.showGoalEditor()
                    }, openToday: { showingPause = false })
                    .padding(FocusDesign.PanelSpace.edge)
                    .frame(width: 360)
                }
            }.buttonStyle(.bordered)
            PlanView(controller: workspace.controller, plan: workspace.plan, navigation: workspace.navigation)
                .frame(height: 370).padding(FocusDesign.Space.control)
                .overlay { RoundedRectangle(cornerRadius: FocusDesign.cornerRadius).strokeBorder(.separator) }
        }
    }

    private var recordsPreview: some View {
        LazyVStack(alignment: .leading, spacing: FocusDesign.Space.section) {
            section(L10n.text("当天时间轴", "Daily timeline")) {
                ReviewDayTimeline(snapshot: workspace.controller.snapshot, date: workspace.referenceDate, filter: .all,
                                  now: workspace.controller.now, selectedSessionID: selectedSessionID,
                                  isRecovering: false, select: { selectedSessionID = $0 },
                                  edit: { editor = .session($0) }, delete: { _ in })
                    .frame(height: 280)
                    .overlay { RoundedRectangle(cornerRadius: FocusDesign.cornerRadius).strokeBorder(.separator) }
            }
            RecentItemsView(controller: workspace.controller)
            section(L10n.text("分类颜色", "Category colors")) {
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
            section(L10n.text("字段与输入", "Form fields")) {
                FocusSurface {
                    VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                        SessionIdentityFields(title: $fieldTitle, categoryID: $fieldCategory,
                                              categories: workspace.controller.snapshot.categories,
                                              initiallyFocused: false, titleIdentifier: "preview.title")
                        Divider()
                        EditorToggle(title: L10n.text("启用备注", "Enable notes"), isOn: $fieldEnabled, identifier: "preview.enabled")
                    }
                }
                NoteInput(text: $fieldNote, identifier: "preview.note", height: FocusDesign.noteInputHeight)
                    .disabled(!fieldEnabled)
            }
            section(L10n.text("编辑记录", "Edit session")) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading,
                          spacing: FocusDesign.Space.row) {
                    Button(L10n.text("补记专注", "Add session")) { editor = .manual }
                        .accessibilityIdentifier("preview.addRecord")
                    Button(L10n.text("编辑记录", "Edit session")) { if let sampleSession { editor = .session(sampleSession) } }
                        .disabled(sampleSession == nil)
                    Button(L10n.text("编辑冲突", "Edit conflict")) {
                        guard var previous = sampleSession else { return }
                        previous.title += L10n.text("（旧草稿）", " (earlier draft)")
                        editor = .session(previous)
                    }
                    .disabled(sampleSession == nil)
                    .accessibilityIdentifier("preview.editConflict")
                    Button(L10n.text("编辑备注", "Edit note")) { if let sampleSession { editor = .note(sampleSession) } }
                        .disabled(sampleSession == nil)
                    let showError = workspace.controller.errorMessage == nil
                    Button(showError ? L10n.text("显示错误反馈", "Show error") : L10n.text("收起错误反馈", "Hide error")) {
                        workspace.controller.errorMessage = showError
                            ? L10n.text("保存失败。当前输入已保留，请重试。", "Couldn’t save. Your edits are still here. Try again.")
                            : nil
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
