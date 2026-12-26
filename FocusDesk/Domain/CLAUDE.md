# Domain/
> L2 | 父级: ../CLAUDE.md

AppLanguage.swift: 匹配系统语言。LanguageContext 发布工作区语言。L10n 选择双语文案。
Records.swift: 定义 V5 业务快照。读取旧备份时补齐分类颜色、提醒、仪式账本与最近事项移除状态。
RecentItems.swift: 按标题与分类聚合可见历史；移除和撤销只提交最近事项标记。
CategoryPalette.swift: 定义分类颜色的固定令牌与自动分配。令牌顺序错开相近色相，前五个两两不相近。界面映射为系统语义色，Domain 不引用 SwiftUI。
CategoryTotals.swift: 单遍裁切片段，同时派生全部与近期分类投入。
FocusHistory.swift: 为仪式与庆祝派生逐日历史、档位、连续天数与名次。FocusYardstick 提供启用中的目标范围与可比阈值。
RitualRule.swift: 判断日结束仪式到期与达成庆祝。收工钟点已到、当天有专注且无未结束记录时，今日仪式具备资格。
FeedbackContract.swift: 定义庆祝与仪式事实、三个呈现协议和试播占用状态。庆祝只含事实，首次与里程碑只多一行文案。
WorkspaceState.swift: 持有唯一快照和 DayFocusTotals 日内缓存。成功提交后通知语言变化。按基线提交快照，独立推进计时检查点。成功替换更新标识，检查点不刷新备份。
DayBoundary.swift: 定义公历日期 CalendarDay 与统计日界 DayBoundary；统计日的唯一实现。
FocusPlan.swift: 定义每日目标与公历倒计时；GoalPauseWindow 按目标差额和收工钟点求最晚开始时间。倒计时的今天由调用方按统计日传入。
FocusPlanController.swift: 从共享快照保存目标、置顶和归档。
ReminderPreferences.swift: 定义可选界面语言、菜单栏与提醒偏好、到达记录和统计日收工时刻。收工默认提前十五分钟。
ReminderContract.swift: 定义在场事件、呈现值和提醒动作。引擎与浮窗共用稍后动作与时长。菜单栏携带目标进度与配速颜色。浮窗携带计数起点。
ReminderPace.swift: 提供配速分界入口；设置与提醒使用同一历史统计口径。
ReminderEngine.swift: 按在场输出浮窗。开工与暂停支持稍后。收工按计划钟点提示一次。
ReminderLedger.swift: 保存轮次、稍后时长与配速分界。兼容旧通知及额度字段。
ReminderEngineLedger.swift: 按日期恢复有序账本。求值只更新当前日条目。恢复旧轮次的已确认在场秒数。凭固定启动资格登记到达。
ReminderPresence.swift: 保存已观察在场区间。回溯离场时扣除误计区间。到点提醒核对持续在场。
ReminderPresentation.swift: 复用 DayFocusTotals，从可见最近事项取开工建议。提供菜单栏配速呈现与收工卡文案。
ReviewInsights.swift: 按统计日交集派生单日片段、聚合事项、峰值小时与上一同期总量。
ReviewSummary.swift: ReviewFilter 由当前快照解析分类与每日目标范围。七日汇总和双语每日摘要共用该范围。
SessionStore.swift: 定义快照存储、计时检查点、备份协议与写入冲突错误。
FocusClock.swift: 注入墙上时间与包含睡眠的持续时间。
TimeMath.swift: DayFocusTotals 保留已确认秒数与开放片段起点。TimeMath 按统计日裁切片段并生成记录清单。
SnapshotValidator.swift: 校验状态、引用、颜色令牌与重叠，未来校验容忍 1 毫秒序列化误差。
SnapshotCodec.swift: 编解码版本化 JSON；冻结导出副本。
SessionController.swift: 维护计时状态机与开始草稿。提供当日总量和目标计入量。按运行标识请求 WorkspaceState 推进检查点。
SessionEditing.swift: 计时中改名、改分类和备注各自核对字段。修正和删除核对原记录。统一提交补记、分类、日界、提醒与到达。恢复核对保护快照并发布替换标识。

时钟跳变时保留检查点前的事实，暂停等待核对。
导入拒绝未来片段；时钟回拨保留已有历史证据。
回顾关闭片段保留事实；开放片段截至 now。
同期截止取 now 与已确认贡献终点的较晚值。
同期截止不越过所选周期末日。
事项按分类与去首尾空白的精确标题聚合。
事项 ID 取贡献成员 UUID 排序首项。
最近记录和日期取实际贡献；活跃日按统计时区去重。
峰值小时累计真实交集；并列选较早小时。
统计日 D 覆盖 D 的 H:00 至 D+1 的 H:00，左闭右开；H 取 0 至 6。
H 点不存在时取跳变瞬间；重复时取第一次。H 为 0 时与午夜日历逐项一致。
表示某一天的 Date 取统计日起点；日期控件按公历日期换算。
修改日界只改派生统计，不改写记录和片段。
历史日一律按当前目标衡量；目标没有历史版本，界面不写“历史达标天数”。
连续天数按保底计算并回溯全部历史；今天未达保底不算中断，从昨天算起。
日结束仪式的名次不超过并列的历史日。此前有投入的日子不足七天时，不宣布纪录与名次。
仪式只在有专注的统计日触发；昨天的仪式只在今天之内可补做，过期丢弃。
达成庆祝每个统计日至多一次；先保存账本，再呈现。
庆祝每天共用动画与尺寸。连续 7、30、100 天只增加副文案。
仪式呈现协议公开试播占用状态，真实仪式求值不能覆盖试播。
仪式试播期间，真实达成仍先登记再呈现脉冲与小卡。
工作区替换时丢弃旧真实仪式，试播示例继续显示。
快照不保存“明天第一件事”：旧备份里的键读取时忽略，SQLite 旧列保留但不读写。
配速只改变菜单栏。超过红线且保底未达时，菜单栏余量改报保底差额。
夏令时重复小时合并；偏移切换处拆分交集。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
