# Domain/
> L2 | 父级: ../CLAUDE.md

Records.swift: 定义 V5 业务快照。读取 V1–V4 时补齐分类颜色、仪式账本与提醒默认值。
CategoryPalette.swift: 定义分类颜色的固定令牌与自动分配。令牌顺序错开相近色相，前五个两两不相近。界面映射为系统语义色，Domain 不引用 SwiftUI。
CategoryTotals.swift: 按统计日裁切片段，派生每个分类的累计投入。只读片段，不存重复累计。
WorkspaceState.swift: 持有唯一快照；统一提交、错误与备份。成功替换更新标识，检查点不刷新备份。
DayBoundary.swift: 定义公历日期 CalendarDay 与统计日界 DayBoundary；统计日的唯一实现。
FocusPlan.swift: 定义每日目标与公历倒计时；计算日期流逝进度。倒计时的今天由调用方按统计日传入。
FocusPlanController.swift: 从共享快照保存目标、置顶和归档。
ReminderPreferences.swift: 定义菜单栏与提醒偏好、到达记录、明天第一件事和统计日收工时刻。
ReminderContract.swift: 定义在场事件、呈现值和提醒动作；隔离规则与系统副作用。
ReminderPace.swift: 提供配速分界入口；设置与提醒使用同一历史统计口径。
ReminderEngine.swift: 纯值状态机产生三级提醒与撤回。统一在场计时与每日额度。
ReminderLedger.swift: 定义每日额度、轮次与自动配速分界的持久值。校验有限额度和已确认秒数。
ReminderEngineLedger.swift: 恢复与导出提醒账本。凭固定启动资格登记到达，重置失真的在场基线。
ReminderPresence.swift: 保存已观察在场区间。回溯离场时扣除误计区间。
ReminderPresentation.swift: 从片段派生当日事实。输出菜单栏文案、提示原因和严重程度。关闭配速同时取消保底文案切换。
ReviewInsights.swift: 按统计日交集派生单日片段、聚合事项、峰值小时与上一同期总量。
ReviewSummary.swift: 按统计日计算七日汇总，周从周一的日界开始；摘要沿用日期和分类范围。
SessionStore.swift: 定义存储、备份能力边界和统一错误。
FocusClock.swift: 注入墙上时间与包含睡眠的持续时间。
TimeMath.swift: 按统计日区间做单次片段交集，供记录筛选与分类累计复用；calendar 只做钟点计算。
SnapshotValidator.swift: 校验状态、引用、颜色令牌与重叠，未来校验容忍 1 毫秒序列化误差。
SnapshotCodec.swift: 编解码版本化 JSON；冻结导出副本。
SessionController.swift: 维护计时状态机与开始草稿；提交交回 WorkspaceState。
SessionEditing.swift: 统一提交补记、修正、日界、分类颜色与提醒事实；分类删除要求无记录引用且不在每日目标范围内；恢复核对完整保护基线并发布替换标识。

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
夏令时重复小时合并；偏移切换处拆分交集。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
