# FocusDesk - Mac 菜单栏专注工作台
Swift 6 + SwiftUI + Swift Charts + Observation + SQLite + Foundation + AppKit

<directory>
FocusDesk/ - 应用身份与原生源码（App、Domain、Persistence、Features、Platform、Resources）
FocusDeskTests/ - 可控时间与本地存储验收
FocusDeskUITests/ - Xcode 原生界面测试
scripts/ - 可复现构建与工程生成
docs/ - 架构、实施契约与验收证据
</directory>
<config>
Package.swift - 命令行构建与 Swift Testing 入口
FocusDesk.xcodeproj - 可选原生工程与 XCUITest 入口
README.md - 构建、运行与本地数据说明
.gitignore - 排除构建、工作区状态和本地数据库
</config>

Git 跟踪源码、工程、测试与验收文档。
仅在用户明确要求时执行 Git 提交。
开发与验收完成后不自动提交。提交说明列明未验证边界。
SQLite 是唯一业务存储。计时和计划经 WorkspaceState 统一提交。
SessionController 维护计时；FocusPlanController 维护目标与倒计时。
统计只读取片段，不存重复累计。SQLite V2 原子迁移 V1。
回顾从片段派生同期、节奏和事项分配，沿用统一分类筛选。
Domain 使用值类型快照；数据库连接留在 MainActor。
AppIdentity 统一名称与数据目录。开发版使用独立 Bundle ID。
默认构建 FocusDesk Dev；日常版沿用 FocusDesk 数据目录。
只访问应用数据目录及用户选择的导入导出文件。
界面采用系统配色、原生控件、列表和工具栏。
FocusDesign 统一字体、间距和灰底分组。
EditorSheet 统一编辑层级、单一滚动区与固定动作。
浮窗负责即时计时；唯一工作台承载概览、记录、计划和设置。
目标和倒计时共用工作台编辑弹层，不各自创建窗口。
工具栏隐藏整条底色，保留原生按钮与 Picker 交互。
结束提示限时展示；备注在浮窗编辑，保存成功才收起。
仅显示任务事实、字段名和必要反馈。
最低 macOS 26.0。新框架 API 以实际 SDK 为准。
默认用 Command Line Tools 当前 SDK 构建，本轮为 macOS 27.2。
Platform/ViewState 为系统 State 别名，避开 CLT 缺少的同名宏。
完整 Xcode 是可选工具。旧 SwiftData 残留已清理。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
