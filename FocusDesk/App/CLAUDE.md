# App/
> L2 | 父级: ../CLAUDE.md

AppServices.swift: 装配唯一快照、备份、显示时钟与提醒服务。隔离验收关闭主动提醒。
FocusDeskApp.swift: 用 MenuBarExtra.window 承载日常浮窗。AppKit 只承载主动提醒，日常浮窗由菜单栏点击打开。
MenuBarTicker.swift: 显式接收控制器。运行与暂停每秒，空闲每分钟、离场五分钟。优先日界与收工。
ReminderCoordinator.swift: 先保存再按在场投递。离场释放未送达文案，返回时重算。工作区替换后重建引擎。

存储打开失败只提供重试，不创建替代空数据库。
测试面板只由显式测试参数打开。
普通窗口 ID 只有 workbench；计划编辑归属于该窗口。
日常浮窗沿用系统宿主；共享控制器与结束草稿保留输入。
用户已开始的明日输入保留至保存或关闭。
在场事实可靠提交。通知与浮窗共用规则输出。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
