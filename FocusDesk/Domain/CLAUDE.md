# Domain/
> L2 | 父级: ../CLAUDE.md

Records.swift: 定义 V3 业务快照；读取 V1、V2 备份时补齐计划默认值，日界取 04:00。
WorkspaceState.swift: 持有唯一快照；计时和计划共用提交、错误及备份。提交声明用途，检查点不刷新备份。
DayBoundary.swift: 定义公历日期 CalendarDay 与统计日界 DayBoundary；统计日的唯一实现。
FocusPlan.swift: 定义每日目标与公历倒计时；计算日期流逝进度。倒计时的今天由调用方按统计日传入。
FocusPlanController.swift: 从共享快照保存目标、置顶和归档。
ReviewInsights.swift: 按统计日交集派生单日片段、聚合事项、峰值小时与上一同期总量。
ReviewSummary.swift: 按统计日计算七日汇总，周从周一的日界开始；摘要沿用日期和分类范围。
SessionStore.swift: 定义存储、备份能力边界和统一错误。
FocusClock.swift: 注入墙上时间与包含睡眠的持续时间。
TimeMath.swift: 按统计日区间做单次片段交集，供记录筛选与分类累计复用；calendar 只做钟点计算。
SnapshotValidator.swift: 校验状态、引用与重叠，未来校验容忍 1 毫秒序列化误差。
SnapshotCodec.swift: 编解码版本化 JSON；冻结导出副本。
SessionController.swift: 维护计时状态机与开始草稿；提交交回 WorkspaceState。
SessionEditing.swift: 通过同一保存路径补记、修正、保存日界及替换数据。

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
