# Shared/
> L2 | 父级: ../CLAUDE.md

ReviewCategoryPicker.swift: 系统 Menu 拥有唯一按钮轮廓；内嵌 Picker 保留分类选择态。
WorkbenchNavigation.swift: 保存唯一工作台的页面、日期和计划编辑目标；浮窗直达计划弹层。

任何编辑弹层存在时，侧栏和外部入口不切走当前页面。
Presentation.swift: 格式化日期、时长和状态；复用系统分类控件与错误提示。
EditorSheet.swift: 统一标题、24 点边距和动作行；EditorField 将标签置于输入上方。
TimeRangeFields.swift: 起止时间并列，单片段隐藏移除；不提交业务数据。
SessionTimeView.swift: 按运行状态刷新显示，使用控制器校准后的时间。

工具栏负责 Liquid Glass；内部控件不重复添加玻璃。
界面状态使用 Platform/ViewState 别名，底层仍为 SwiftUI.State。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
