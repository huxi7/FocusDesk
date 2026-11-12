# Platform/
> L2 | 父级: ../CLAUDE.md

ViewState.swift: 仅为 SwiftUI.State 定义别名，避开 SDK 27 同名宏。
LifecycleBridge.swift: 装配提醒服务，隔离参数可直开提醒宿主。退出前保存并等待后台备份。
WindowAttachment.swift: 定位所属窗口；分栏装配后配置约束动画，保留原生侧栏按钮。
LoginItem.swift: 封装 SMAppService.mainApp；系统状态是唯一事实来源，开关不停留在请求值。
PresenceMonitor.swift: 从空闲秒数、锁屏、屏幕与会话事件生成在场切换；双时钟跳变后等待新输入。
ReminderNotifications.swift: 串行提交系统通知；首次送达才申请权限，按版本撤回旧通知并回传动作。
StatusItemController.swift: 桥接系统菜单栏按钮与日常浮窗；单独投递非激活提醒，不创建第二个状态项。
StatusItemTitle.swift: 生成系统色标题和小尺寸提示圆点。开发前缀保持常色。
StatusPanel.swift: 主动提醒的非激活宿主，保留玻璃绘制余量；日常浮窗不经过此宿主。
StatusPanelState.swift: 向系统标签发布菜单栏值；共享提醒模式和草稿，替换工作区后重置。

暂停和空闲时不保存检查点。退出失败保持进程运行。
持续时钟包含睡眠；桥接层不关闭睡眠中的片段。
隔离 UI 测试可指定深色外观，不改系统偏好。
登录项不写 SQLite 或 UserDefaults。目标状态已成立的系统错误不提示。
系统报告未找到时仍允许尝试开启，以注册结果为准。
在场来源只读取输入空闲秒数。离场切换回溯到最后输入。
通知动作不写快照。控制器确认成功后才结束提醒。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
