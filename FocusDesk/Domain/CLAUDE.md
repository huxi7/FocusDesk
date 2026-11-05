# Domain/
> L2 | 父级: ../CLAUDE.md

Records.swift: 定义 V2 业务快照；读取 V1 备份时补齐计划默认值。
WorkspaceState.swift: 持有唯一快照；计时和计划共用提交、错误及备份。
FocusPlan.swift: 定义每日目标与公历倒计时；计算日期流逝进度。
FocusPlanController.swift: 从共享快照保存目标、置顶和归档。
ReviewInsights.swift: 按日期交集派生单日片段、聚合事项、峰值小时与上一同期总量。
ReviewSummary.swift: 按固定时区计算七日汇总；摘要沿用日期和分类范围。
SessionStore.swift: 定义存储、备份能力边界和统一错误。
FocusClock.swift: 注入墙上时间与包含睡眠的持续时间。
TimeMath.swift: 共享当日日边界，单次片段交集供记录筛选与分类累计复用。
SnapshotValidator.swift: 校验状态、引用与重叠，未来校验容忍 1 毫秒序列化误差。
SnapshotCodec.swift: 编解码版本化 JSON；冻结导出副本。
SessionController.swift: 维护计时状态机与开始草稿；提交交回 WorkspaceState。
SessionEditing.swift: 通过同一保存路径补记、修正及替换数据。

时钟跳变时保留检查点前的事实，暂停等待核对。
导入拒绝未来片段；时钟回拨保留已有历史证据。
回顾关闭片段保留事实；开放片段截至 now。
同期截止取 now 与已确认贡献终点的较晚值。
同期截止不越过所选周期末日。
事项按分类与去首尾空白的精确标题聚合。
事项 ID 取贡献成员 UUID 排序首项。
最近记录和日期取实际贡献；活跃日按统计时区去重。
峰值小时累计真实交集；并列选较早小时。
夏令时重复小时合并；偏移切换处拆分交集。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
