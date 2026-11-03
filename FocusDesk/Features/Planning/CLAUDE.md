# Planning/
> L2 | 父级: ../CLAUDE.md

PlanView.swift: 工作台计划页；组合每日目标摘要和倒计时列表，不创建窗口。
DailyGoalEditor.swift: 小时与分钟编辑时长，分段选择分类范围；外部变更要求重新载入。
CountdownList.swift: 明确编辑按钮，次级菜单置顶与归档；编辑交给统一导航。
CountdownEditor.swift: 纵向名称与原生日期输入；起算日期折叠，保留归档与冲突保护。

弹层复用 EditorSheet；高度随内容确定，不维护估算高度。
视图通过 FocusPlanController 提交计划。
取消表单不保存；保存成功才关闭附属表单。
浮窗最多显示两条置顶日期。
置顶已满时列出占用项；恢复归档后默认不置顶。
归档独占时首次展开；手动收起后保持选择。
编辑期间记录或时区变化，先载入最新内容再保存。
新建入口传空名称；已命名且失踪的记录禁止复活。
PlanView 与 CountdownList 不持有 sheet 或窗口身份。
工作台通过 showGoalEditor、showCountdownEditor 承载编辑。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
