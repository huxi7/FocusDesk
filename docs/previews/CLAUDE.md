# previews/
> L2 | 父级: ../CLAUDE.md

panel-paused-light.png: 浅色暂停面板，展示进展线索、目标和两项日期。
panel-paused-dark.png: 深色暂停面板，验证文字与主要动作对比度。
panel-running.png: 运行面板，验证累计时长与暂停动作。
panel-ended.png: 开始表单下方短时展示结束反馈和备注入口。
panel-note.png: 浮窗内直接编辑备注，不跳转工作台。
panel-idle.png: 空闲面板，验证开始表单与最近事项入口。
panel-one-date.png: 单条置顶日期与中文长名称的浮窗布局。
panel-no-dates.png: 没有置顶日期时收起倒计时区块。
review-light.png: 浅色七日概览，显示指标卡、每日投入和片段统计。
review-dark.png: 深色七日概览；侧栏系统材质尚待实机核对。
review-expanded.png: 1280 点宽窗，完整展示四列指标、节奏与并列分配。
review-narrow.png: 780 点窄窗，完整展示两列指标和纵向分配。
review-this-week.png: 本周概览，区分当前日和未来日。
review-empty.png: 无记录概览，检查空数据指标与占位。
records.png: 记录与详情，验证日期、选择、片段时间轴和备注。
records-compact.png: 900 点窗口，检查历史日期工具栏的尺寸与分组。
records-wide-dark.png: 1280 点深色窗口，检查工具栏布局。
records-narrow-780.png: 最窄窗口，检查短日期、筛选图标与内容分隔线。
records-narrow-840.png: 窄窗口，检查系统工具栏分组和内容宽度。
records-long-category.png: 窄窗口的长分类名，检查紧凑入口。
records-long-category-wide.png: 宽窗口的长分类名，检查标题截断边界。
records-resize-expanded.png: 780 扩至 980 点，检查工具栏恢复完整入口。
records-resize-contracted.png: 980 缩至 780 点，检查工具栏切换紧凑入口。
settings.png: 单页设置，集中分类、备份与版本信息。
settings-narrow.png: 窄工作台中的单页设置。
settings-after-records.png: 同窗从记录进入设置，检查工具栏无残留。
records-after-settings.png: 同窗从设置返回记录，检查时间导航和动作恢复。
goal.png: 每日目标表单，验证小时、分钟与分类范围。
dates.png: 统一计划页，展示每日目标和倒计时列表。
plan-narrow.png: 窄工作台中的计划页与行内操作。
date-editor.png: 简化日期表单，目标日期优先，起算日期折叠。
date-new-pin-full.png: 新建时主面板已满，显示占用项并禁用置顶。
dates-archived.png: 仅有归档记录时展开列表，提供编辑和恢复。
toolbar-controls.png: 原生胶囊和分类控件，检查轮廓、选择态与标题。
date-navigation.png: 单独检查日期在前、翻日在后的间距。
calendar.png: 检查系统图形月历的日期范围和选择操作。

sheet-countdown-light.png: 浅色倒计时分组字段，按内容收缩。
sheet-countdown-dark.png: 深色倒计时分组字段。
sheet-goal-light.png: 浅色每日目标与分类选择。
sheet-goal-dark.png: 深色每日目标与分类选择。
sheet-manual-light.png: 浅色补记，核对字段与片段摘要。
sheet-manual-dark.png: 深色补记，核对输入框边界。
sheet-session-light.png: 浅色多片段记录编辑。
sheet-session-dark.png: 深色多片段记录编辑。
sheet-note-light.png: 浅色备注弹层，核对多行输入边界。
sheet-note-dark.png: 深色备注弹层。
sheet-goal-disabled.png: 停用目标后禁用时长输入，隐藏分类范围并收缩弹层。
sheet-session-multiline-error.png: 多行错误压缩内容视口，取消与保存保持在弹层内。
sheet-goal-many.png: 23 项分类限高滚动，动作保持可见。
sheet-session-many-error.png: 八片段与错误提示共存，弹层低于 540 点。

所有 PNG 来自真实 SwiftUI 视图的原生离屏渲染。
示例数据固定于 2026-11-02，不表示用户实际投入。
当前图片对应 0.2.8（15）内容布局，共 50 张。
回顾、记录和设置使用带标题栏的窗口捕获。
工具栏尺寸与重叠通过实际视图边界断言检查。
玻璃折射与背景合成不可用这些 PNG 验收。
侧栏或玻璃按钮的黑色区域属于未完成的材质合成。
不能将这些区域认定为视觉验收通过。
重建时运行 WorkbenchRenderingTests 并指定输出目录。
截图不构成实际点击或辅助功能验收。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
