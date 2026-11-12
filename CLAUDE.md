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
概览并列累计与日均，日投入与专注节奏各占整行。
统计只读取片段，不存重复累计。SQLite V5 原子迁移 V1–V4，分类按创建顺序补色。
统计日从日界起算，默认 04:00，可设 00:00–06:00；全产品只有这一种“天”。
DayBoundary 是统计日的唯一实现；片段起止与峰值小时保持真实钟点。
备份在后台串行写入。非检查点提交才排队。
备份按日 7、周 4、月 12 分级保留。
登录时打开以系统登录项状态为准，应用不另存开关。
同名事项按分类与精确标题聚合，原始记录保持独立。
每日记录以时间轴展示全部片段；空白只表示未记录。
回顾从片段派生同期、节奏和事项分配，沿用统一分类筛选。
Domain 使用值类型快照；数据库连接留在 MainActor。
AppIdentity 统一名称与数据目录。开发版使用独立 Bundle ID。
默认构建 FocusDesk Dev；日常版沿用 FocusDesk 数据目录。
只访问应用数据目录及用户选择的导入导出文件。
界面采用系统配色、原生控件、列表和工具栏。
FocusDesign 区分浮窗和工作台间距。区块标题对齐卡片外缘。
设置与工作台共用 12 点内边距卡片；字段组以系统细线分隔。
详情按真实时长绘制片段。
EditorSheet 内容左右各 24 点，滚动条位于外缘。
单行字段左标签右值，长备注单独成区。
MenuBarExtra.window 承载日常浮窗，系统绘制外缘与材质。
NSPanel 仅承载不抢焦点的主动提醒。
设置以工具栏分段控件切换显示、提醒、时间、数据四个分区。
设置保存失败只在所属行标红，不重建控件。设置不编辑分类与目标。
分类页新建、改名、改色、归档分类；没有记录的分类才可删除。
分类颜色只加速识别，分类名始终与色点同时可见；未分类回落系统灰。
运行与暂停的菜单栏时长逐秒刷新，显示不触发逐秒写盘。
提醒浮窗不抢焦点。主动输入后才取得焦点。
提醒规则只读取快照与在场事件。App 统一执行副作用。
提醒额度先保存后投递。工作区替换后按导入账本重建引擎。
唯一工作台承载概览、记录、计划、分类和设置。
开发版侧栏底部提供界面预览，位于设置上方。
预览复用真实组件，独立内存示例不写入业务工作区。
目标和倒计时共用工作台编辑弹层，不各自创建窗口。
工具栏隐藏整条底色，保留原生按钮与 Picker 交互。
工具栏密度由窗口宽度决定，侧栏收放保持按钮身份。
系统提供唯一侧栏按钮，展开时位于侧栏标题区内部。
时间轴与编辑弹层分开声明内容和滚动条边距。
结束提示限时展示；备注在浮窗编辑，保存成功才收起。
仅显示任务事实、字段名和必要反馈。
设置重构与正向反馈设计见 docs/SETTINGS_AND_RITUAL_DESIGN.md。
激励只由真实专注驱动。不做签到、打卡与任务式成就。
不做插件市场、任务系统、云同步、社交、番茄钟与 AI 总结。
最低 macOS 26.0。新框架 API 以实际 SDK 为准。
默认用 Command Line Tools 当前 SDK 构建，本轮为 macOS 27.2。
Platform/ViewState 为系统 State 别名，避开 CLT 缺少的同名宏。
完整 Xcode 是可选工具。旧 SwiftData 残留已清理。
应用共用 A9 原生白灰圆点图标，源文件位于 Resources。
私有 GitHub 构建机编译分层图标，本机校验摘要后装配。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
