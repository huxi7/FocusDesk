# scripts/
> L2 | 父级: ../CLAUDE.md

build.sh: 核对 SDK 和图标摘要，装配分层资源后签名；两种身份分目录。
native-icon.py: 编译或校验图标；向两种身份的应用写入同一资源。
icon-build.yml: 私有图标构建仓库的工作流模板；选择最新已安装 Xcode。
generate_project.py: 生成含预编译图标的工程；Debug 开发身份，Release 日常身份。
seed-dev.sh: 编译独立示例工具；显式参数才写入 Dev 空库。
seed-dev.swift: 按统计日创建两周模拟记录；拒绝运行中 Dev 和已有数据，保存前保护。
test-core.sh: 运行全部业务、SQLite 磁盘和文件备份测试。
toolchain.sh: 选择 CLT 当前 SDK；分别传入最低系统与实际 SDK 版本。

本机脚本不切换全局开发目录，不安装软件。
icon-build.yml 仅在私有图标仓库编译图标，不上传应用源码。
两个构建共用源码及优化等级，通过 Bundle ID 选择数据目录。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
