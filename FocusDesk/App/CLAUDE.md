# App/
> L2 | 父级: ../CLAUDE.md

AppServices.swift: 装配唯一快照、计时、计划、导航与备份；隔离测试数据。
FocusDeskApp.swift: 声明浮窗与唯一工作台；跨浮窗开合保留备注草稿。
MenuBarTicker.swift: 独立刷新标签，运行每秒，空闲仅等日期边界。

存储打开失败只提供重试，不创建替代空数据库。
测试面板只由显式测试参数打开。
普通窗口 ID 只有 workbench；计划编辑归属于该窗口。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
