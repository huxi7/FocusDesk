# Planning/
> L2 | 父级: ../CLAUDE.md

PlanView.swift: 组合目标灰卡与倒计时卡片列表；编辑入口在标题行。
DailyGoalEditor.swift: 先启用，再设时长和统计分类；停用保留配置。
CountdownList.swift: 标题切换进行中与已归档，共用列表卡；整行打开编辑，图标与文字标明浮窗显示状态，按最新记录恢复和撤销。
CountdownEditor.swift: 名称使用无框右对齐字段；目标日期优先，起算日期折叠。

弹层复用 EditorSheet 与 EditorRow，不嵌套灰底分组。
名称与标签同排。小时和分钟保留数字控件。
目标与列表标题对齐灰卡外缘；正文使用卡内边距。
视图通过 FocusPlanController 提交计划。
取消表单不保存；保存失败保留草稿。
倒计时的新建和编辑共用浮窗显示开关。
浮窗最多显示两条置顶日期。
置顶已满时列出占用项；已归档开关禁用。
归档位于弹层底部，与保存动作独立。
有未保存改动先确认；归档只提交状态并关闭。
列表从快照归档转变生成撤销反馈，只保存记录 ID。
撤销与恢复从最新快照查找仍归档记录，再调用 toggleArchive。
撤销不覆盖后续字段修改；恢复默认不置顶。
仅有归档项时选中已归档。新建后显示进行中。
编辑期间记录或时区变化，先载入最新内容再保存。
倒计时的今天与新建默认日期按统计日计算。
新建入口传空名称；已命名且失踪的记录禁止复活。
PlanView 与 CountdownList 不持有 sheet 或窗口身份。
工作台通过 showGoalEditor、showCountdownEditor 承载编辑。
PreviewFixtures 仅初始化展开和撤销提示状态，不写业务快照。
PlanView 转发列表预览；倒计时编辑支持展开起算日期预览。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
