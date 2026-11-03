# Persistence/
> L2 | 父级: ../CLAUDE.md

SQLiteConnection.swift: 封装系统 SQLite3；参数绑定与严格字段解码，失败回滚。
SQLiteSchema.swift: 定义 V2 六表结构；原子升级 V1，保留记录精度。
SQLitePlanStorage.swift: 在调用方事务内读写目标与倒计时。
SQLiteSessionStore.swift: 主线程差量写入；事务提交成功后更新已保存快照。
AppPaths.swift: 按 AppIdentity 隔离数据库与备份；日常版沿用原目录。
BackupService.swift: 实现 SnapshotBackup；验证后原子替换，保留七个有效日期。

数据库使用 WAL 与 FULL 同步。外键始终启用。
FocusDesk 保存日常数据；FocusDesk-Dev 保存开发数据。
两者位于系统 Application Support；不自动复制记录。
UUID 主键忽略字母大小写，与值类型解析一致。
user_version 为 2，application_id 为 0x4644534B。
SQLite REAL 保存 Date.timeIntervalSinceReferenceDate 的 Double。
JSON V2 使用毫秒时间格式；继续解码 V1。
V1 数据库在单一事务内添加倒计时表和目标字段。
读事务覆盖六表，写事务使用 BEGIN IMMEDIATE。
外部连接提交后，下一次保存重新读取差量基线。
未知版本、异库或损坏数据均报错，不自动清空。
正式数据仅来自 Workspace.sqlite；旧 SwiftData 文件已清理。
恢复保护快照不参与每日备份轮换。
日志只写错误域和代码，不写事项及备注。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
