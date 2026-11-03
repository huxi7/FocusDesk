/**
 * [INPUT]: 依赖统一分组表单、EditorSheet、备份与工作台导航。
 *          ViewState 复用系统 State，避开 SDK 27 同名宏。
 * [OUTPUT]: 在主窗口内集中呈现分类、本机备份和版本信息。
 * [POS]: 编辑时锁定工作台页面；导入校验后才暂停，保护成功后才确认替换。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var controller: SessionController
    @Bindable var backup: BackupService
    @Bindable var navigation: WorkbenchNavigation
    @ViewState private var categoryTarget: CategoryEditorTarget?
    @ViewState private var preparedImport: PreparedImport?
    @ViewState private var showArchived = false
    @ViewState private var transferMessage: String?

    private var activeCategories: [CategoryRecord] {
        controller.snapshot.categories.filter { !$0.isArchived }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var archivedCategories: [CategoryRecord] {
        controller.snapshot.categories.filter(\.isArchived)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FocusDesign.Space.section) {
                categoriesSection
                backupSection
                if controller.errorMessage != nil { ControllerErrorNotice(controller: controller) }
                GroupBox("关于") {
                    VStack(spacing: FocusDesign.Space.row) {
                        LabeledContent(AppIdentity.current.displayName, value: appVersion)
                        LabeledContent("统计时区", value: controller.snapshot.timeZoneIdentifier)
                    }
                }
            }
            .frame(maxWidth: FocusDesign.pageWidth)
            .padding(FocusDesign.Space.page)
            .frame(maxWidth: .infinity)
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

    private var categoriesSection: some View {
        VStack(alignment: .leading, spacing: FocusDesign.Space.row) {
            HStack {
                Text("分类").font(FocusDesign.sectionTitle)
                Spacer()
                Button("新建分类", systemImage: "plus") {
                    categoryTarget = CategoryEditorTarget(category: nil)
                }
                .disabled(controller.isRecovering)
                .accessibilityIdentifier("settings.addCategory")
            }
            FocusSurface {
                VStack(spacing: FocusDesign.Space.row) {
                    if activeCategories.isEmpty {
                        Text("暂无分类").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(activeCategories) { category in categoryRow(category) }
                    if !archivedCategories.isEmpty {
                        DisclosureGroup("已归档（\(archivedCategories.count)）", isExpanded: $showArchived) {
                            VStack(spacing: FocusDesign.Space.row) {
                                ForEach(archivedCategories) { category in categoryRow(category) }
                            }.padding(.top, FocusDesign.Space.row)
                        }
                    }
                }
            }
        }
    }

    private var backupSection: some View {
        GroupBox("本机备份") {
            VStack(alignment: .leading, spacing: FocusDesign.Space.group) {
                LabeledContent("最近成功备份") {
                    if let date = backup.lastSuccess {
                        Text(FocusPresentation.date(date, timeZone: FocusPresentation.timeZone(for: controller.snapshot), time: true))
                    } else {
                        Text("尚无成功备份").foregroundStyle(.secondary)
                    }
                }
                if let error = backup.lastError, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(FocusDesign.detail).foregroundStyle(.red).textSelection(.enabled)
                }
                HStack(spacing: FocusDesign.Space.row) {
                    Button("导出备份…", systemImage: "square.and.arrow.up", action: exportBackup)
                        .accessibilityIdentifier("settings.export")
                    Button("从备份恢复…", systemImage: "arrow.counterclockwise", action: prepareImport)
                        .accessibilityIdentifier("settings.import")
                    Spacer(minLength: 0)
                }
                Text("保留最近 7 份每日备份。恢复前自动保存当前数据。")
                    .font(.caption).foregroundStyle(.secondary)
                if let transferMessage {
                    Text(transferMessage).font(FocusDesign.detail).foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.transferResult")
                }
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
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if controller.perform({ try backup.export(controller.snapshot, to: url, now: controller.now) }) {
            transferMessage = "已导出到 \(url.lastPathComponent)。"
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
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        _ = controller.perform {
            let candidate = try backup.read(from: url, now: controller.now)
            if controller.currentSession?.status == .running { try controller.pause() }
            let protection = try backup.protect(controller.snapshot, now: controller.now)
            preparedImport = PreparedImport(candidate: candidate, original: controller.snapshot,
                                            protectionURL: protection, fileName: url.lastPathComponent)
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
    @FocusState private var focused: Bool

    init(controller: SessionController, target: CategoryEditorTarget) {
        self.controller = controller
        self.target = target
        _name = State(initialValue: target.category?.name ?? "")
    }

    var body: some View {
        EditorSheet(title: target.category == nil ? "新建分类" : "重命名分类", controller: controller, width: 400) {
            FocusSurface {
                EditorField("名称") {
                    TextField("分类名称", text: $name)
                        .focused($focused).accessibilityLabel("分类名称")
                        .accessibilityIdentifier("settings.categoryName")
                }
            }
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
        .onAppear { focused = true }
    }
}
