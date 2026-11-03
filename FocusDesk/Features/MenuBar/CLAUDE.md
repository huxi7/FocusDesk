# MenuBar/
> L2 | 父级: ../CLAUDE.md

MenuBarLabel.swift: 显示状态与等宽时长；开发版始终带 Dev 前缀。
MenuPanel.swift: 保留系统材质；打开工作台前收起浮窗，结束提示八秒后消失。
CurrentSessionPanel.swift: 暂停或继续与结束专注分开呈现；成功结束交回浮窗。
SessionCompletion.swift: 持有短时结束反馈和浮窗备注；编辑与保存失败保留草稿。
PlanPreview.swift: 今日总量与分类目标分开计算；静态日期行直接进入工作台编辑。

今日专注始终显示全部确认时长，目标进度沿用目标分类范围。
倒计时只显示名称、目标日期与剩余天数；未置顶时收起整个区块。
日期点击进入工作台计划页的编辑表单，全部入口打开计划页。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
