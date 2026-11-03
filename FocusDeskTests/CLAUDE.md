# FocusDeskTests/
> L2 | 父级: ../CLAUDE.md

TestSupport.swift: 可控双时钟、失败存储和独立快照，隔离真实用户数据。
AppIdentityTests.swift: 验证日常原库保留、开发记录隔离与同日备份互不覆盖。
SessionControllerTests.swift: 计时闭环、重复动作、正常退出与失败重试。
SessionCompletionTests.swift: 验证结束反馈过期、浮窗备注保留与保存失败重试。
RecoveryTests.swift: 检查点恢复、多段确认、反复重开与时钟跳变。
TimeMathTests.swift: 午夜交集、夏令时日、秒精度与固定时区。
EditingTests.swift: 补记、跨日修正、分类归属与非法草稿拒绝。
SnapshotCodecTests.swift: JSON 往返、运行副本冻结与替换事务失败。
SerializationPrecisionTests.swift: 小数 Date 往返、即时文件恢复与未来时间拒绝。
SQLiteTestAccess.swift: 独立 SQLite3 连接注入 trigger 故障并读取落盘证据。
PersistenceTests.swift: SQLite 回滚、差量写入、回拨证据、精确重开和坏库保留。
FocusPlanTests.swift: 验证计划交错提交、日期边界和分类摘要范围。
ReviewInsightsTests.swift: 验证同期截止、分类、暂停空隙、跨日和夏令时指标。
WorkbenchRenderingTests.swift: 检查工具栏、单一滚动与弹层高度；覆盖长错误和停用目标。
WorkbenchNavigationTests.swift: 验证计划直达入口、已有草稿保护和取消不写快照。
PlanPersistenceTests.swift: 验证 V1 原子迁移、计划回滚与完整快照往返。
BackupTests.swift: 七日轮换、保护文件保留、写盘故障和手动导出。

使用 Swift Testing。所有存储与控制器操作受 MainActor 约束。
磁盘测试只创建独立临时目录，结束后删除该目录。
swift test 默认包含真实 SQLite 事务与重开测试。
scripts/test-core.sh 使用 CLT 当前 SDK，本轮为 27.2。
SDK 标识与最低运行版本由共享链接参数明确区分。
自动化测试通过不代表原生界面通过。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
