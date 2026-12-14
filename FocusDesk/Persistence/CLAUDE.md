# Persistence/
> L2 | 父级: ../CLAUDE.md

WorkspaceWriter.swift: 以文件锁持有本机工作区写入权。锁覆盖数据库打开和计时恢复。
SQLiteConnection.swift: 封装系统 SQLite3；参数绑定、严格字段解码、失败回滚与 WAL 截断检查点。
SQLiteSchema.swift: 定义 V5 六表结构；V1–V4 单事务升级并补分类颜色，旧库原子补齐账本与最近事项列；完整快照校验先于提交。
SQLitePlanStorage.swift: 在调用方事务内读写目标、倒计时、提醒、账本、最近事项标记和仪式状态 JSON；迁移补齐旧目标字段。
SQLiteSessionStore.swift: 语言随显示偏好写入 JSON。一致读取 V5 快照。事务内检查基线，差量写入或推进计时检查点。事务提交成功后更新已保存快照，正常退出前合并 WAL。
AppPaths.swift: 按 AppIdentity 隔离数据库与备份；日常版沿用原目录。
BackupService.swift: 主线程门面；提交后排队，同一统计日只写最新一份；保护、导出、读取以 async 交给后台；发布最近成功与错误。
BackupArchive.swift: actor 串行执行全部文件操作；验证后原子替换，热路径只比较进程内记录，新建当日文件后才轮换。
BackupRetention.swift: 按 restic 语义保留每日备份：最近 7 个日、4 个 ISO 周、12 个月各留最新一份。

数据库使用 WAL 与 FULL 同步。外键始终启用。
FocusDesk 保存日常数据；FocusDesk-Dev 保存开发数据。
两者位于系统 Application Support；不自动复制记录。
UUID 主键忽略字母大小写，与值类型解析一致。
user_version 为 5，application_id 为 0x4644534B。
SQLite REAL 保存 Date.timeIntervalSinceReferenceDate 的 Double。
JSON V5 使用毫秒时间格式；继续解码 V1–V4，缺失的日界取 4，缺失的颜色按创建顺序补齐。
workspace JSON 列保存提醒偏好、首件事项、到达、日账本和仪式状态。
categories.color_token 保存分类颜色令牌，可空；迁移按创建顺序写入。
列内 JSON 日期使用 Foundation 参考纪元，保留 Double 精度。
workspace.day_start_hour 保存日界，列约束限定 0 至 6。
每日备份文件按统计日命名。启动扫描在后台只解码最新的有效文件。
编码、写盘、校验与轮换都不占主线程；退出最多等待 5 秒让排队写入完成。
轮换按有备份的桶计数，长期不用不会清空旧备份。
V1 数据库升级时添加倒计时表和目标字段。
V1–V4 升级补齐日界、提醒字段和分类颜色，目标缺失保底取目标与 2 小时的较小值。
DDL、目标 JSON、双版本与完整快照校验处于同一事务。
读事务覆盖六表，写事务使用 BEGIN IMMEDIATE。
外部连接提交后，下一次写入比对已存快照。冲突时保留磁盘内容。
未知版本、异库或损坏数据均报错，不自动清空。
正式数据仅来自 Workspace.sqlite；旧 SwiftData 文件已清理。
恢复保护快照不参与每日备份轮换。损坏的每日文件保留为证据，不占名额。
日志只写错误域和代码，不写事项及备注。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
