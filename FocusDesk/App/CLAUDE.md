# App/
> L2 | 父级: ../CLAUDE.md

AppServices.swift: 装配唯一快照、计时、计划、导航与备份；显式参数定位开发预览。
FocusDeskApp.swift: 声明浮窗、唯一工作台和开发预览命令；显式参数可启动验收窗口。
MenuBarTicker.swift: 独立刷新标签，运行每秒，空闲仅等下一日界。

存储打开失败只提供重试，不创建替代空数据库。
测试面板只由显式测试参数打开。
普通窗口 ID 只有 workbench；计划编辑归属于该窗口。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
