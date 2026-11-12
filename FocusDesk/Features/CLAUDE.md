# Features/
> L2 | 父级: ../CLAUDE.md

Shared/: 定义视觉常量与分组；复用编辑外壳、分类与时钟。
Workbench/: 提供唯一普通窗口，业务导航与开发入口共用侧栏。
Preview/: 用隔离示例呈现真实组件，支持内容、宽度与外观切换。
MenuBar/: 呈现状态入口与日常计时面板。
History/: 浏览聚合概览与每日时间轴；按日期和分类定位原始记录。
Planning/: 组合每日目标与倒计时；编辑表单在工作台弹层保留草稿。
Settings/: 编辑通用与提醒偏好、分类，导出与替换本机快照。

View 通过 SessionController 或 FocusPlanController 提交动作。
复杂草稿留在普通窗口或控制器中。
主要计时动作使用 Liquid Glass；工具栏自动提供共享玻璃。
工具栏控件使用固有尺寸，不硬编码高度或叠加玻璃。
内容不叠加玻璃，不添加宣传标题或引导口号。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
