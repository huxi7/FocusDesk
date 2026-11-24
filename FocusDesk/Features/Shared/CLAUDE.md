# Shared/
> L2 | 父级: ../CLAUDE.md

DesignSystem.swift: 共享边距、字体与庆祝令牌。浮窗四边 16 点，副浮窗圆角 20 点；达成小卡固定 224 × 96 点，圆章 48 点，使用系统强调色与静态软影。EditorRow 对齐文字或组合标签与控件。
HeroDuration.swift: 总结性时长的唯一排版：数字放大，单位缩小并退为次要色。仪式面板、概览本期卡与提醒计数共用；只排版，不决定时长格式。
CategoryColor.swift: 分类令牌到系统语义色的唯一映射，附分类色点组件。颜色只加速识别，分类名始终与色点同屏。
CategoryLabel.swift: CategoryColor 的组合层，色点与分类名在此成对出现。提供布局内标签、系统菜单选项标签与可换行的分类范围文字；后两者只接受图像，改用同一映射绘成的色点图像。
ReviewCategoryPicker.swift: 系统 Menu 拥有唯一按钮轮廓；内嵌 Picker 保留分类选择态。分类选项前带色点，“全部分类”不带。
WorkbenchNavigation.swift: 保存页面与编辑目标。页面声明顺序即侧栏顺序。目标与倒计时编辑一律进入计划页。拦截导航时保留草稿。

任何编辑弹层存在时，侧栏和外部入口不切走当前页面。
Presentation.swift: 格式化日期、时长和状态；补记默认时段按统计日；原生分类选择器显示当前值与系统按钮底色，当前值与每个选项都带分类色点。
日历格式器按时区和格式在主线程复用。几何刷新只格式化日期值。
EditorSheet.swift: 固定标题与动作；常规宽 420 点，补记宽 500 点；短长表单左右同为 24 点，滚动条位于外缘。
NoteInput.swift: 抵消原生文本容器行内距，使文字对齐卡片内容边缘；支持多行和内部滚动。
TimeRangeFields.swift: 单层片段卡片以系统细线分隔摘要与时间；起止宽窗并列、窄窗分行。
SessionTimeView.swift: 按运行状态刷新显示，使用控制器校准后的时间。

工具栏负责 Liquid Glass；内部控件不重复添加玻璃。
FocusDesign 定义视觉常量；业务视图组合共享组件。
自绘分组标题对齐卡片外缘，正文向内缩进。
设置、业务详情与编辑复用同一间距层级。
卡片独占四边 12 点内边距。列表仅在相邻行间留空。
界面状态使用 Platform/ViewState 别名，底层仍为 SwiftUI.State。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
