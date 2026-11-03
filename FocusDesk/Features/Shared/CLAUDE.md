# Shared/
> L2 | 父级: ../CLAUDE.md

DesignSystem.swift: 定义间距、字体与灰底分组；统一字段、开关与月历输入。
ReviewCategoryPicker.swift: 系统 Menu 拥有唯一按钮轮廓；内嵌 Picker 保留分类选择态。
WorkbenchNavigation.swift: 保存唯一工作台的页面、日期和计划编辑目标；浮窗直达计划弹层。

任何编辑弹层存在时，侧栏和外部入口不切走当前页面。
Presentation.swift: 格式化日期、时长和状态；复用系统分类控件与错误提示。
EditorSheet.swift: 固定标题与动作；测量内容和错误高度，短表单收缩。
TimeRangeFields.swift: 灰底卡片容纳并列起止时间；移除只改多片段草稿。
SessionTimeView.swift: 按运行状态刷新显示，使用控制器校准后的时间。

工具栏负责 Liquid Glass；内部控件不重复添加玻璃。
FocusDesign 定义视觉常量；业务视图组合共享组件。
滚动内容右侧留出 20 点，滚动条不覆盖卡片动作。
界面状态使用 Platform/ViewState 别名，底层仍为 SwiftUI.State。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
