# 架构

计时 View → SessionController → WorkspaceState → SessionStore → SQLite。
计划 View → FocusPlanController → 同一个 WorkspaceState。
WorkspaceState 持有唯一快照、错误与备份入口。
计划控制器从当前快照变更，不保存独立副本。
WorkbenchNavigation 只保存选择和表单草稿。
WorkbenchView 独占普通窗口与外层 NavigationSplitView。
概览、记录、计划和设置都嵌入该窗口。
开发版在设置上方增加界面预览；正式身份拒绝该导航目标。
预览独占内存 SQLite 和固定时钟，复用真实组件，不接入业务备份。
目标与日期编辑使用同一窗口的附属弹层。
LifecycleBridge 只向控制器发送退出与检查点事件。
LoginItemSetting 每次从系统读取登录项状态，应用不另存开关。
TimeMath 只读取值类型，不依赖界面或数据库。
MenuBarTicker 独立刷新标签，避免标签内动态容器触发布局重入。

## 应用身份

AppIdentity 将 Bundle ID 映射为名称与数据目录。
界面与 AppPaths 使用同一映射，不按安装路径猜测版本。
日常版 local.focusdesk.app 沿用 FocusDesk 目录。
开发版 local.focusdesk.app.dev 使用 FocusDesk-Dev 目录。
未打包及未知标识默认开发身份，避免读写日常数据。
数据库、每日备份和恢复保护快照均按版本隔离。
历史记录不自动复制；日常版继续读取原库。

命令行默认构建开发版；production 参数生成日常版。
日常产物置于 production.noindex，避免 Spotlight 重复收录。
Xcode Debug 与 Release 分别使用开发、日常身份。
Swift 模块和可执行文件名称始终为 FocusDesk。

## 事实与发布

WorkspaceSnapshot 是业务值类型边界。
SQLite 连接只由 MainActor 内的存储实现持有。
控制器构造候选快照，WorkspaceState 校验并保存。
保存成功后，Observation 才发布快照。
保存失败保留旧快照及用户草稿。

工作记录不是长期任务。暂停关闭片段，继续新增片段。
切换用一次保存同时结束旧记录并创建新记录。
持久化层差量更新各表。
BEGIN IMMEDIATE 与 COMMIT 覆盖全部变更，失败则 ROLLBACK。

V3 schema 包含 categories、sessions、segments、workspace、recovery、countdowns。
workspace.daily_goal 保存可选目标；workspace.day_start_hour 保存日界。分类引用由快照校验。
V1、V2 迁移在一个事务内新增字段、表并更新两个版本号。
迁移失败同时回滚 DDL 和版本号。
迁移前后检查完整性与外键；不改写旧记录及片段。
主键、外键和部分唯一索引约束记录归属与运行数量。
user_version 标记 schema 版本，application_id 标记数据库身份。
未知版本、异库和损坏文件不自动重建。
WAL 支持一致读取；synchronous=FULL 保证提交同步策略。
数据库时间保存 Date 参考纪元秒数，保留原始 Double 精度。

## 时间

持续时间由片段起止时间计算。
没有按秒累加的缓存总数。
菜单栏累计本条记录的全部片段；今日统计只计算日期交集。
DayBoundary 在固定统计时区内求统计日，支持夏令时。
统计日 D 覆盖 D 的 H:00 至 D+1 的 H:00；H 默认 4，可设 0 至 6。
全产品只有这一种“天”；钟点类事实仍按真实钟点。
片段采用左闭右开区间，相接不算重叠。
导入的未来时间校验容忍一毫秒序列化误差。
编辑表单仍严格拒绝用户填写的未来片段。

SystemFocusClock 同时读取 Date 和 mach_continuous_time。
持续时钟包含系统睡眠。正常唤醒不关闭片段。
墙上时间与持续时间偏差超过五秒时，进入核对流程。
界面先冻结到最后确认时刻，下一次检查点持久化恢复提示。
回拨时保留已有时间证据，新建或继续须等待时钟合法。

意外重启把开放片段关闭在 lastConfirmedAt。
之后区间成为 pending，不参与统计。
恢复确认允许多个不重叠片段，缺口保持空白。
确认结果先保存，成功后才清除 pending。

## 目标与日期

DailyGoal 只保存目标秒数、分类范围和启用状态。
未配置时显示实际投入，不擅自启用六小时目标。
范围为 nil 时统计全部专注，指定分类时只取所选分类。
超过目标后进度条保持满格，累计仍显示实际时长。
浮窗今日专注始终统计全部分类；目标进度单独计算。

CalendarDay 保存公历年月日，不用 86400 秒猜测天数。
倒计时按工作区时区得到今天，日期差在日历中计算。
开始日到截止日表示时间流逝，不表示学习完成度。
浮窗仅显示名称、目标日期和剩余天数，不显示日期流逝条。
目标日期与起算日期常显，标签靠左，原生日期控件靠右。
到期当天显示“就是今天”，过期显示“已过 N 天”。
最多两项可以置顶；归档保留数据，恢复后默认不置顶。
计时、目标和倒计时共用 SQLite 事务、备份及导入保护。

## 回顾

ReviewSummary 复用 TimeMath 的每日片段交集。
ReviewInsights 派生同期对比、日片段、聚合事项和峰值小时。
同名事项按分类与精确标题聚合，保留原记录身份用于展开定位。
小时指标按真实时间交集累计，不按开始时刻归桶。
同期范围回退七个统计日，截止时刻按统计时区对齐。
跨日片段统计一次，逐日绘图再按日边界拆分。
概览通过 ReviewRhythm 和 ReviewDistribution 展示派生值。
默认近七天；本周和上周以周一的日界为边界。
统计不保存另一份累计时长。
每日总时长使用 Swift Charts；分类汇总单独显示。
图表点击区用原生 Button 支持键盘和辅助功能。
NavigationSplitView 负责主导航，ReviewDayTimeline 负责片段选择。
宽内容区并列详情，窄内容区在时间轴与详情间切换。
时段与分类由窗口工具栏承载，设置入口位于工作台侧栏底部。
分类筛选靠左，时间导航居中。
记录页的复制与补记位于最右侧。
页面名称仅在侧栏出现，顶栏不重复显示。
菜单窗口保留系统背景，仅主要计时动作使用玻璃。
时段使用 SwiftUI segmented Picker；设置共用工作台卡片。
分类使用系统 Menu；菜单内 Picker 按 ReviewFilter 回写。
内容分栏由 ReviewRecordsSplit 限制在安全区域。
系统侧栏不再驱动嵌套的 AppKit 分栏。
窗口采用 unified，保留系统标准比例与液态玻璃。
工具栏区分选择控件与按钮，分类和新增各自独立。
工具栏内部不另设 glass 样式。
时段、翻日、日期、分类和记录动作保留系统共享背景。
布局通过原生位置与分组确定，不靠隐藏背景避让重叠。
ReviewDateNavigator 用独立 ToolbarItem 分离翻日与日期。
日期入口在前，翻日操作在后；两者相邻并共同居中。
紧凑与完整入口使用不同工具栏 ID，避免旧尺寸残留。
内容分隔线保留拖动光标，悬停和拖动时线条不变。
翻日使用 navigation ControlGroup；显示时钟更新跨日状态。
图形月历只更新导航或草稿，不直接写业务记录。
Platform/ViewState 仅为系统 State 别名，避开 SDK 27 同名宏。
点击日期只更新导航，保留时段与分类筛选。
摘要导出使用当前日期与分类范围。
记录详情按日显示贡献，跨日时才补充完整累计。

## 文件恢复

业务库和 JSON 备份职责分开。
主库使用 Workspace.sqlite。
JSON 备份使用 Unix 毫秒日期和 schemaVersion=3；解码继续接受 V1、V2。
WorkspaceState 只在非检查点提交后刷新当日备份；比较使用进程内记录，不解码其他备份。
新建当日文件后才按日 7、周 4、月 12 轮换；损坏文件保留为证据。
导出冻结的是副本。恢复不会自动开始计时。
新 JSON 写入同目录临时文件，解码验证后原子替换。
备份轮换仅在新快照成功后执行。

导入先解码并验证完整快照。
暂停后保存保护快照，再展示替换确认。
确认期间发生数据变化，会重建保护并再次要求核对。
替换失败回滚，不先清空并提交。


## 视觉与编辑边界

FocusDesign 定义共享间距、字体、分组与字段组件。
WorkbenchView 对齐区块标题与卡片外缘。设置固定在侧栏底部。
设置共用工作台卡片；详情左侧名称，右侧投入，顶部固定操作。
补记与计划共用左标签右值字段。名称无框输入，分类使用系统选择器。
EditorSheet 与工作台共用外置分组标题。
EditorSheet 测量内容和错误高度，固定标题与提交动作。
补记与修改共用 SessionEditor，概览不再提供补记入口。
短长表单的内容左右同为 24 点，滚动条单独位于外缘。
所有备注编辑保存前比较载入基线，冲突不覆盖新内容。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
