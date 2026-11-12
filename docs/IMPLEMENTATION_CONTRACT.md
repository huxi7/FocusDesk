# 模块接口与所有权

## 共享状态

WorkspaceSnapshot V5 是唯一业务值类型边界。
WorkspaceState 持有 snapshot、errorMessage 和 backupService。
commit(candidate, at:kind:) 校验、保存，然后发布；kind 为 checkpoint 时不刷新备份。
kind 为 replacement 时，成功保存后改变 replacementID。
提醒协调器观察该标识，替换失败不重建引擎。
DayBoundary(snapshot) 是统计日的唯一入口。
update(at:_:) 从当前快照执行同步变更。
所有提交在 MainActor 执行，不跨 await 保存旧副本。
保存失败不发布状态；表单草稿保持原值。

## 计时

SessionController 维护计时状态机与双时钟校准。
init(store:clock:) 保留既有测试和启动接口。
workspace 暴露共享状态；snapshot 是其只读投影。
start、pause、resume、end、switchSession 和 checkpoint 保留原语义。
计时成功提交后才更新 lastReading。
恢复时保存已确认检查点，不把时钟回拨解释为数据损失。
编辑、分类和导入继续经 SessionController 提交。

## 计划

FocusPlanController 持有同一 WorkspaceState。
当前时间由 SessionController.now 注入，不绕过时钟校准。
saveGoal、saveCountdown、togglePin 和 toggleArchive 只改计划字段。
DailyGoal 保存目标秒数、保底秒数、收工钟点、分类范围与启用状态。
CountdownRecord 保存年月日、名称、置顶与归档状态。
FocusPlanValidation 约束日期、分类引用与两项置顶上限。

## 存储与备份

SQLiteSessionStore 是 SessionStore 的唯一正式实现。
SQLiteSchema 原子升级 V1–V4 至 V5，按创建顺序补齐分类颜色，并拒绝未知身份和版本。
SQLitePlanStorage 复用调用方连接和事务，不单独提交。
业务日期保持原 Double 精度；倒计时使用公历日期字符串。
SnapshotCodec 解码 V1–V5，导出 V5。
BackupService 按日 7、周 4、月 12 保留每日备份，保护快照独立保留。
BackupService.schedule 只排队；BackupArchive actor 执行编码与全部文件操作。
protect、export、read 是 async；await 之后必须核对用户快照基线。
idle 等待扫描与队列排空；退出桥最多等待五秒。
saveDayStartHour 经同一提交路径保存日界。
LoginItemService 隔离 SMAppService；测试注入假实现。
导入前暂停、保护；预览期间变化则重新保护并确认。

## 界面与导航

AppServices 装配计时、计划、备份、提醒及 WorkbenchNavigation。
显示时钟通过 start(controller:) 绑定共享控制器；暂停仍逐秒刷新。
MenuPanel(controller:navigation:) 组合日常动作与计划提醒。
WorkbenchView 独占普通窗口、导航侧栏与计划编辑弹层。
HistoryView(controller:navigation:) 组合概览与记录。
工具栏按左侧分类、居中时间、右侧动作分配空间。
页面名称由侧栏表达；时段和翻日保留系统玻璃背景。
SettingsView 恢复通用、分类、备份与关于；菜单栏与提醒按需展开。
时段使用 SwiftUI segmented Picker，系统接管选择和交互。
ReviewCategoryPicker 用 Menu 承载按钮，内部 Picker 按 ReviewFilter 回写。
窄栏分类显示图标；完整名称由帮助文字和辅助功能提供。
分类控件不再经 NSViewRepresentable 嵌入工具栏。
主要计时动作使用 glassProminent；底栏使用普通按钮。
不提供自定义颜色或按钮材质实现。
ViewState 直接别名 SwiftUI.State；不增加新的状态实现。
ReviewOverview 使用 Swift Charts 显示每日总时长。
ReviewInsights 只读派生同期、片段、聚合事项和小时交集，不写入数据库。
ReviewDayTimeline 按日裁切并展示全部匹配片段。
ReviewTaskTotal 保留成员记录标识、覆盖天数与最近贡献记录。
ReviewRhythm 按日显示片段；ReviewDistribution 显示分类和事项排行。
DailyGoalEditor 和 CountdownEditor 提交计划信息草稿。
CountdownList 整行请求编辑；浮窗显示与归档归属 CountdownEditor。
归档反馈只保留 ID，撤销从最新快照执行恢复，不写旧字段。
PlanView 同页组合每日目标摘要与倒计时列表。
目标表单冻结初始草稿；外部目标变化后要求重新载入。
CountdownEditor 比较打开时快照与当前记录，冲突时拒绝保存。
日期弹层只写表单草稿，取消表单不提交。
ReviewDateNavigator(controller:navigation:) 提供日期工具栏组。
当前日期在前，翻日操作在后，整组位于内容区中央。
ReviewDayControls 使用系统导航控件组，不自定按钮高度。
ReviewDateButton 只显示短日期；工具栏提供玻璃和点击区域。
日期选择使用系统图形 DatePicker，不独立实现月历。
普通窗口 ID：workbench。test-panel 仅由显式测试参数打开。
打开普通窗口后激活应用；常规启动只显示菜单栏。
WorkbenchNavigation 只持有页面、筛选、记录标识和草稿。
PlanEditorTarget 表达目标或日期编辑，保证只存在一个计划弹层。
任何编辑或导入确认存在时，侧栏和外部入口不切走当前页面。
独立备注和预览弹层同样登记保护；拦截后显示必要反馈。
浮窗直接请求编辑目标，不先打开独立的列表窗口。
它不持有可写的业务快照。

## 提醒与系统通道

ReminderContract 是规则、在场、通知和浮窗之间的值接口。
ReminderEngine.evaluate 只产出值；handle 登记动作意图。
ReminderEngineLedger 在首次求值前恢复账本，求值后导出账本。
ReminderCoordinator 先保存账本，再发送通知或显示浮窗。
离场不补发待投递内容；返回后沿用额度并重算文案。
saveReminderLedger 从最新快照合并到达，纯账本使用 checkpoint。
通知调用控制器；浮窗回报已提交动作，协调器只核对结果。
系统通知带版本标识，撤回后迟到的回调不再执行。
工作区替换后清空待保存输出，重建引擎并恢复导入账本。

PresenceSource 发布在场切换；resetsHistory 丢弃失真的历史。
PresenceMonitor 只读取空闲秒数、锁屏、屏幕、会话与睡眠状态。
StatusPresenting 只接收菜单栏值和提醒，不写业务快照。
StatusPanelState 保留同一工作区的输入草稿与两种浮窗模式。
ReminderPace 优先读取匹配当日口径的账本分界，缺失时从历史计算。

## 开发预览与备注基线

AppIdentity.supportsInterfacePreview 只允许开发身份。
WorkbenchNavigation 同时限制入口和目标页，不只隐藏按钮。
PreviewWorkspace 独占内存 SQLite 和固定时钟，不装配业务备份。
InterfacePreviewView 直接调用真实组件，重置新建隔离工作区。
updateNote(id:note:expectedNote:) 在同一次同步提交前比较备注。
省略基线保留旧接口，编辑入口必须传入载入时的备注。
冲突后保留草稿；载入最新备注是明确的替换操作。

## 验证

Swift Testing 使用可控时钟和独占临时目录。
SQLite 故障测试在独立连接注入 ABORT。
离屏视图验证按显式环境变量输出 PNG。
XCUITest 需要完整 Xcode，未执行不能标记通过。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
