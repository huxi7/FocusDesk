# MenuBar/
> L2 | 父级: ../CLAUDE.md

MenuBarLabel.swift: 系统菜单栏读取提醒呈现值，显示等宽时长与等级；开发版带 Dev 前缀。
MenuPanel.swift: 普通模式只显示计时与今日摘要；提醒模式增加事实与动作。工作区替换后清除草稿。
CurrentSessionPanel.swift: 暂停与继续共用 Command-Shift-P；计时动作不占用 Return。
SessionCompletion.swift: 分离备注草稿与载入基线；冲突拒绝覆盖，明确重新载入才替换草稿。
PlanPreview.swift: 今日总量独立于分类目标；目标动作靠近进度，置顶倒计时突出天数。
MenuReminderHeader.swift: 显示提醒起点与次数。只提供关闭、稍后与明日输入。

结束提示八秒后收起；编辑、冲突和写盘失败保留草稿。
备注比较由 Domain 串行提交完成；重新载入不写存储。
今日专注始终显示全部确认时长，目标进度沿用目标分类范围；今日按统计日计算。
倒计时展示名称、目标日期与剩余天数；未置顶时隐藏整个倒计时区。
日常浮窗沿用 MenuBarExtra.window；360 点正文四边留白 16 点。
行距 12 点，分组和正文到固定页脚的间距为 16 点。
日期点击进入工作台计划页的编辑表单，全部入口打开计划页。
导航沿用现有调用；已有编辑草稿的激活反馈由工作台提供。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
