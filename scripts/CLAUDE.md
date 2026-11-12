# scripts/
> L2 | 父级: ../CLAUDE.md

build.sh: 核对 SDK 和图标摘要，装配分层资源后签名；两种身份分目录。
native-icon.py: 编译或校验图标；向两种身份的应用写入同一资源。
icon-build.yml: 私有图标构建仓库的工作流模板；选择最新已安装 Xcode。
generate_project.py: 生成含预编译图标的工程；Debug 开发身份，Release 日常身份。
seed-dev.sh: 编译独立示例工具；显式选择空库填充或无备份重置。
seed-dev.swift: 校验 30 组快照并经单事务写入 Dev；拒绝并发，replace 显式清空且不备份。
seed-sample.swift: 生成 120 日学习进度、变动节奏、暂停与跨夜片段、到达和计划；不连接存储。
test-core.sh: 运行全部业务、SQLite 磁盘和文件备份测试。
toolchain.sh: 选择 CLT 当前 SDK；分别传入最低系统与实际 SDK 版本。

本机脚本不切换全局开发目录，不安装软件。
icon-build.yml 仅在私有图标仓库编译图标，不上传应用源码。
两个构建共用源码及优化等级，通过 Bundle ID 选择数据目录。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
