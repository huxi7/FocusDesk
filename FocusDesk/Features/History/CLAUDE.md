# History/
> L2 | 父级: ../CLAUDE.md

HistoryView.swift: 概览提供统计筛选；记录页提供补记与编辑。
ReviewRecordsSplit.swift: 静态内容分隔线；保留拖动与系统调宽光标。
ReviewDateNavigator.swift: 居中翻日与日期；系统提供玻璃背景和独立月历。
ReviewOverview.swift: 自适应指标与趋势；同期对比使用相同截止时刻。
ReviewRhythm.swift: 按日展示片段与未记录时间；日期点击进入记录。
ReviewDistribution.swift: 分类占比与事项排行；宽窗并列，窄窗纵排。
SessionDetail.swift: 灰底分组展示记录事实与片段时间轴；备注复用 EditorSheet。
SessionEditor.swift: 补记与修改共用草稿表单；新增片段自动滚入视口。
RecoveryEditor.swift: 核对待确认区间，支持排除、全部与多段保留。

概览、列表与复制摘要共享分类筛选。
记录列表按日期和分类浏览，顶部只显示当日投入。
WorkbenchView 独占侧栏；回顾页不创建导航分栏。
月历选日即时更新记录；点外部或 Esc 收起。
分类靠左，时间导航居中。
复制与补记仅在记录页出现，位于最右侧。
时间导航先显示当前日期，再显示前一天、今天、后一天。
页面名称只在侧栏出现，顶栏不重复显示。
工具栏按钮不固定高度或叠加玻璃。
时段与翻日保留系统共享玻璃背景及原生选择滑块。
分隔线悬停或拖动时不变色、不变粗。
内容宽度不足 720 点时，分类显示图标，日期省略年份。
内容分栏不嵌套 AppKit 分栏，不追加侧栏插值动画。
记录列表保留拖动和辅助功能调宽；详情至少预留 300 点，列表可扩至 420 点。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
