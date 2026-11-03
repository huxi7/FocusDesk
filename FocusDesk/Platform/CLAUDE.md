# Platform/
> L2 | 父级: ../CLAUDE.md

ViewState.swift: 仅为 SwiftUI.State 定义别名，避开 SDK 27 同名宏。
LifecycleBridge.swift: 转发退出、睡眠和唤醒；每 30 秒尝试运行检查点。
WindowAttachment.swift: 定位视图所属窗口；弱引用用于收起浮窗，闭包取消顶栏分隔线。

暂停和空闲时不保存检查点。退出失败保持进程运行。
持续时钟包含睡眠；桥接层不关闭睡眠中的片段。
隔离 UI 测试可指定深色外观，不改系统偏好。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
