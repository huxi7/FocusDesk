/**
 * [INPUT]: 依赖 ReminderSettings、共享卡片、EditorSheet、备份、工作台导航与 LoginItemSetting。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 恢复通用、分类、备份和关于卡片；菜单栏与提醒按需展开。
 * [POS]: 编辑时锁定工作台页面；导入校验后才暂停，保护成功后才确认替换。备份文件操作在后台执行，期间禁用导出和恢复。
 *        登录项状态每次从系统回读；日界经控制器提交，失败重建控件回读当前值。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var controller: SessionController
    @Bindable var backup: BackupService
    @Bindable var navigation: WorkbenchNavigation
    var loginItem = LoginItemSetting.shared
    @ViewState private var categoryTarget: CategoryEditorTarget?
    @ViewState private var preparedImport: PreparedImport?
    @ViewState private var showArchived = false
    @ViewState var showsReminderSettings = false
    @ViewState private var transferMessage: String?
    /// 导出或读取备份在后台进行时为真，防止重复触发。
    @ViewState private var transferring = false
    @ViewState private var failedDayStartSaveCount = 0

    private var activeCategories: [CategoryRecord] {
        controller.snapshot.categories.filter { !$0.isArchived }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var archivedCategories: [CategoryRecord] {
        controller.snapshot.categories.filter(\.isArchived)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                    generalSection
                    DisclosureGroup(isExpanded: $showsReminderSettings) {
                        ReminderSettings(controller: controller, editGoal: { navigation.showGoalEditor(on: .settings) })
                            .padding(.top, FocusDesign.Space.row)
                    } label: {
                        Text("菜单栏与提醒").font(FocusDesign.sectionTitle)
                    }
                    .disclosureGroupStyle(RowDisclosureStyle())
                    .accessibilityIdentifier("settings.reminderOptions")
                    categoriesSection
                    backupSection
                    aboutSection
                }
                .frame(maxWidth: FocusDesign.pageWidth)
                .padding(FocusDesign.Space.page)
                .frame(maxWidth: .infinity)
            }
            if controller.errorMessage != nil {
                ControllerErrorNotice(controller: controller)
                    .padding(.horizontal, FocusDesign.Space.page)
                    .padding(.bottom, FocusDesign.Space.row)
            }
        }
        .groupBoxStyle(FocusGroupBoxStyle())
        // 用户可能在系统设置中改过登录项：出现和重新激活时回读。
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
        .onChange(of: categoryTarget != nil || preparedImport != nil, initial: true) { _, presented in
            navigation.isPagePresenting = presented
        }
        .sheet(item: $categoryTarget) { target in
            CategoryEditor(controller: controller, target: target)
        }
        .sheet(item: $preparedImport) { prepared in
            ImportReview(controller: controller, backup: backup, prepared: prepared) {
                transferMessage = "恢复完成。"
            }
        }
    }

    private var generalSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                EditorToggle(title: "登录时打开", isOn: Binding(get: { loginItem.isOn }, set: { enabled in
                    _ = controller.perform { try loginItem.setEnabled(enabled) }
                }), identifier: "settings.loginItem")
                switch loginItem.status {
                case .requiresApproval:
                    HStack(spacing: FocusDesign.Space.row) {
                        Text("系统设置中尚未允许").font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("打开登录项设置") { loginItem.openSystemSettings() }
                            .buttonStyle(.borderless).font(.callout)
                            .accessibilityIdentifier("settings.loginItemApproval")
                    }
                case .notFound:
                    Text("系统未找到本应用的登录项").font(.caption).foregroundStyle(.secondary)
                case .enabled, .disabled:
                    EmptyView()
                }
                Divider()
                EditorRow("一天开始于") {
                    Picker("一天开始于", selection: Binding(get: { controller.snapshot.dayStartHour }, set: { hour in
                        if !controller.perform({ try controller.saveDayStartHour(hour) }) { failedDayStartSaveCount += 1 }
                    })) {
                        ForEach(DayBoundary.startHours, id: \.self) { hour in
                            Text(String(format: "%02d:00", hour)).monospacedDigit().tag(hour)
                        }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                    .id(failedDayStartSaveCount)
                    .accessibilityIdentifier("settings.dayStartHour")
                }
            }
        } label: { Text("通用") }
    }

    private var categoriesSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 0) {
                if activeCategories.isEmpty {
                    Text("暂无分类").foregroundStyle(.secondary)
                }
                categoryRows(activeCategories)
                if !archivedCategories.isEmpty {
                    Divider().padding(.vertical, FocusDesign.Space.control)
                    DisclosureGroup("已归档（\(archivedCategories.count)）", isExpanded: $showArchived) {
                        categoryRows(archivedCategories)
                            .padding(.top, FocusDesign.Space.control)
                    }.disclosureGroupStyle(RowDisclosureStyle())
                }
            }
        } label: {
            HStack {
                Text("分类")
                Spacer()
                Button("新建分类", systemImage: "plus") {
                    categoryTarget = CategoryEditorTarget(category: nil)
                }
                .buttonStyle(.bordered)
                .disabled(controller.isRecovering)
                .accessibilityIdentifier("settings.addCategory")
            }
        }
    }

    private var backupSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: FocusDesign.Space.control) {
                EditorRow("最近成功备份") {
                    if let date = backup.lastSuccess {
                        Text(FocusPresentation.dayLabel(date, timeZone: FocusPresentation.timeZone(for: controller.snapshot), format: "yyyy/M/d HH:mm"))
                            .monospacedDigit().textSelection(.enabled)
                    } else {
                        Text("尚无成功备份").foregroundStyle(.secondary)
                    }
                }
                if let error = backup.lastError, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.red).textSelection(.enabled)
                }
                Divider()
                HStack(spacing: FocusDesign.Space.control) {
                    Button("导出备份…", systemImage: "square.and.arrow.up", action: exportBackup)
                        .accessibilityIdentifier("settings.export")
                    Button("从备份恢复…", systemImage: "arrow.counterclockwise", action: prepareImport)
                        .accessibilityIdentifier("settings.import")
                    Spacer(minLength: 0)
                }
                .buttonStyle(.bordered).disabled(transferring)
                Text("每日备份按日保留 7 份、按周 4 份、按月 12 份。恢复前自动保存当前数据。")
                    .font(.caption).foregroundStyle(.secondary)
                if let transferMessage {
                    Text(transferMessage)
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.transferResult")
                }
            }
        } label: { Text("本机备份") }
    }

    private var aboutSection: some View {
        GroupBox {
            VStack(spacing: FocusDesign.Space.control) {
                EditorRow(AppIdentity.current.displayName) { Text(appVersion).foregroundStyle(.secondary) }
                Divider()
                EditorRow("统计时区") { Text(controller.snapshot.timeZoneIdentifier).foregroundStyle(.secondary) }
            }
        } label: { Text("关于") }
    }

    private func categoryRows(_ categories: [CategoryRecord]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                if index > 0 { Divider() }
                categoryRow(category)
                    .padding(.top, index == 0 ? 0 : FocusDesign.Space.control)
                    .padding(.bottom, index == categories.count - 1 ? 0 : FocusDesign.Space.control)
            }
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版本"
    }

    private func categoryRow(_ category: CategoryRecord) -> some View {
        HStack(spacing: FocusDesign.Space.row) {
            Text(category.name)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("重命名") { categoryTarget = CategoryEditorTarget(category: category) }
                .buttonStyle(.borderless)
                .accessibilityLabel("重命名分类 \(category.name)")
            Button(category.isArchived ? "恢复" : "归档") {
                _ = controller.perform { try controller.archiveCategory(id: category.id) }
            }
            .buttonStyle(.borderless).foregroundStyle(.secondary)
            .accessibilityLabel("\(category.isArchived ? "恢复" : "归档")分类 \(category.name)")
        }
        .disabled(controller.isRecovering)
    }

    private func exportBackup() {
        transferMessage = nil
        let panel = NSSavePanel()
        panel.title = "导出 \(AppIdentity.current.displayName) 备份"
        panel.prompt = "导出"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(AppIdentity.current.dataDirectoryName)-\(exportDate).json"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = controller.snapshot
        let now = controller.now
        transferring = true
        Task {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if await controller.performAsync({ try await backup.export(snapshot, to: url, now: now) }) {
                transferMessage = "已导出到 \(url.lastPathComponent)。"
            }
            transferring = false
        }
    }

    private var exportDate: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = FocusPresentation.timeZone(for: controller.snapshot)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: controller.now)
    }

    private func prepareImport() {
        transferMessage = nil
        let panel = NSOpenPanel()
        panel.title = "选择 \(AppIdentity.current.displayName) 备份"
        panel.prompt = "读取备份"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        transferring = true
        Task {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            _ = await controller.performAsync {
                let candidate = try await backup.read(from: url, now: controller.now)
                if controller.currentSession?.status == .running { try controller.pause() }
                // 保护的就是确认页比较的原始数据；等待期间若有新提交，确认页会重新保护。
                let original = controller.snapshot
                let protection = try await backup.protect(original, now: controller.now)
                preparedImport = PreparedImport(candidate: candidate, original: original,
                                                protectionURL: protection, fileName: url.lastPathComponent)
            }
            transferring = false
        }
    }
}

private struct CategoryEditorTarget: Identifiable {
    let id = UUID()
    let category: CategoryRecord?
}

private struct CategoryEditor: View {
    @Bindable var controller: SessionController
    let target: CategoryEditorTarget
    @Environment(\.dismiss) private var dismiss
    @ViewState private var name: String

    init(controller: SessionController, target: CategoryEditorTarget) {
        self.controller = controller
        self.target = target
        _name = State(initialValue: target.category?.name ?? "")
    }

    var body: some View {
        EditorSheet(title: target.category == nil ? "新建分类" : "重命名分类", controller: controller) {
            EditorTextField(title: "名称", prompt: "输入分类名称", text: $name,
                            identifier: "settings.categoryName")
        } actions: {
            Spacer()
            Button("取消", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(target.category == nil ? "添加" : "保存") {
                if controller.perform({ try controller.saveCategory(id: target.category?.id, name: name) }) { dismiss() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || controller.isRecovering)
            .accessibilityIdentifier("settings.saveCategory")
        }
    }
}
