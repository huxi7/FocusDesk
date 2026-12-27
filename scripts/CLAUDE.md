# scripts/
> L2 | 父级: ../CLAUDE.md

build.sh: 核对 SDK 和图标摘要，装配许可证与分层资源并签名输出唯一 FocusDesk.app；默认开启界面预览，--public 剥离预览。
check.sh: 统一质量硬闸门；串联核心测试、图标摘要、GEB 结构校验、120 日示例校验与应用构建，透传 --public。
check_geb.py: 校验全仓 L3 头部、L2 成员同构、生产文件行数、控件单语标题、日志与 Bash 变量边界。
deploy.sh: 更新 /Applications/FocusDesk.app。先验签并核对预览开关，再保护活跃计时、备份 SQLite 和替换本机应用。
generate_project.py: 生成含许可证与预编译图标的统一 FocusDesk Xcode 工程与测试方案。
icon-build.yml: 私有图标构建仓库的工作流模板；选择最新已安装 Xcode。
native-icon.py: 编译或校验图标；向应用包写入分层图标资源。
sandbox.sh: 以 --test-data-directory 在独立临时目录启动隔离 FocusDesk 进程；支持空库、120 日示例与真实库只读副本。
seed-dev.sh: 编译独立 120 日示例工具；验证样本或写入指定隔离沙盒目录。
seed-dev.swift: 校验 30 组 V5 快照或写入隔离目录；硬拒绝写入真实学习库。
seed-sample.swift: 生成 120 日学习进度、V5 分类配色、变动节奏、暂停与跨夜片段、到达和计划；不连接存储。
test-core.sh: 运行全部业务、SQLite 磁盘和文件备份测试。
toolchain.sh: 选择 CLT 当前 SDK；分别传入最低系统与实际 SDK 版本。

本机脚本不切换全局开发目录。
icon-build.yml 仅在私有图标仓库编译图标，不上传应用源码。
deploy.sh 只替换应用本体，不修改用户数据库、设置或每日备份。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
