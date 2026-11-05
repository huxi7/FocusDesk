# scripts/
> L2 | 父级: ../CLAUDE.md

build.sh: 核对 SDK 后原子替换可执行文件并签名；开发版与日常候选分目录。
generate_project.py: 生成 Xcode 工程；Debug 使用开发身份，Release 使用日常身份。
seed-dev.sh: 编译独立示例工具；显式参数才写入 Dev 空库。
seed-dev.swift: 创建两周模拟记录；拒绝运行中 Dev 和已有数据，保存前保护。
test-core.sh: 运行全部业务、SQLite 磁盘和文件备份测试。
toolchain.sh: 选择 CLT 当前 SDK；分别传入最低系统与实际 SDK 版本。

脚本不切换全局开发目录，不安装软件，不发布构建。
两个构建共用源码及优化等级，通过 Bundle ID 选择数据目录。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
