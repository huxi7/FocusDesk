# Workbench/
> L2 | 父级: ../CLAUDE.md

WorkbenchView.swift: 唯一窗口容器；四页共用连续侧栏，工具栏隐藏底色。

概览、记录、计划和设置共用一个窗口。
功能页面不创建第二个导航分栏或普通窗口。
浮窗通过 WorkbenchNavigation 直接定位页面与编辑目标。
计划表单只在保存成功后关闭，取消不写入数据。
编辑或导入确认期间锁定页面，外部入口只激活窗口。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
