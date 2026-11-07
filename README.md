# FocusDesk

一个原生 Mac 菜单栏专注工作台。随手开始，随时继续，看见每天的投入。

工具栏采用系统标准比例与液态玻璃；分类和新增各自独立。
分类位于左侧，时间导航居中，复制与补记位于最右侧。
记录页先显示当前日期，再显示前一天、今天和后一天。
时段使用系统分段选择器；日期保留短格式，宽度按内容确定。
概览显示同期对比、每日投入、专注节奏和投入分配；倒计时直接编辑和置顶。
保留每日目标、日期倒计时和七日回顾。
界面只显示记录、字段和操作，不附加宣传标题或引导段落。

Swift 6 · SwiftUI · Observation · SQLite。最低 macOS 26.0。
仅本机存储，无账号、云同步、任务系统或 Obsidian 读写。

## 使用

日常打开 `/Applications/FocusDesk.app`，应用入口在菜单栏。
安装副本已通过 LaunchServices 注册。
Spotlight 通常会在系统索引收录后显示 `FocusDesk`。
项目里的 `build/FocusDesk Dev.app` 是开发版。
开发版在 Spotlight、菜单栏和窗口中带有 Dev 标记。
开发版使用独立数据库和备份，可以与日常版同时打开。
已有专注记录继续由日常版使用，开发版从空记录开始。
显式测试参数仍可切换至内存或指定测试目录。

输入具体事项，选择可选分类，然后开始正向计时。
暂停和继续属于同一条记录。结束后可从最近事项开始下一条记录。
结束后直接保存，下方短时提示可打开浮窗内备注。编辑草稿不自动收起。

浮窗直接显示全部今日投入；每日目标按所选分类单独计算进度。
目标可以关闭，达到目标后实际时长继续累计。
日期倒计时突出剩余天数和目标日期，浮窗最多显示两项。
浮窗中点击目标编辑或日期，直接打开工作台的对应编辑弹层。
日期名称和目标日优先填写，起算日期可按需展开。
点击倒计时整行编辑；浮窗显示和归档位于编辑弹层。归档后列表提供撤销。
浮窗已满时显示占用项；归档后的恢复默认不置顶。

普通窗口统一为工作台：概览、记录、计划和设置。
计划页集中每日目标与倒计时；设置集中分类、备份和版本信息。
设置入口固定在侧栏左下角；补记入口仅在记录页。
编辑器共用字段规则与固定底部动作；名称左对齐，长表单统一滚动。
开发版侧栏底部、设置上方提供“界面预览”，在当前窗口查看真实组件。
预览可切换宽度、外观与示例状态，保存和归档只影响内存示例。
⌘1 打开工作台，⌘, 在同一窗口进入设置。
概览支持近 7 天、本周、上周及分类筛选。
周从周一开始；未来日期显示“未到”，空白日期显示“未记录”。
点击日期柱子直接进入当天记录；筛选保持不变。
累计专注与日均投入并列。同期比较使用相同截止时刻，日均包含未记录日。
概览突出总投入与同期变化，显示有记录天数、聚合事项与投入最多的时段。
七日时间带呈现专注片段；空白表示未记录时间。
投入排行按同分类、同名事项累计；展开后可查看成员记录并进入具体日期。
记录按日期和分类展示当天时间轴，起止时刻、事项与时长同屏可见。
窄窗口先浏览时间轴，宽窗口并列详情。详情按真实时长绘制片段。
浮窗与工作台备注都有基线保护，旧草稿不会静默覆盖新内容。
记录分隔线保持静态细线，支持系统调宽光标，拖动仅影响内容区。
工具栏可复制当前日期和分类范围内的摘要，手动粘贴到自己的笔记。
点击日期打开系统月历，前一天、今天和后一天可直接切换。
跨午夜按实际日期拆分时间贡献，记录本身保持完整。
统计时区在首次运行时保存，不随系统时区变化重排历史。

锁屏和正常睡眠继续累计。正常退出先保存暂停。
意外退出后，仅保留最后成功检查点之前的确认时间。
其余区间由用户排除、确认全部或拆成多段核对；恢复后保持暂停。

## 构建

构建使用独立 Command Line Tools，无需完整 Xcode。
当前脚本通过 xcrun 选择已安装 SDK，本轮为 macOS 27.2；部署目标仍为 macOS 26.0。
构建与链接使用相同 SDK，打包前检查 Mach-O 标识。
当前 CLT 缺少 SDK 27 的 SwiftUIMacros 插件，ViewState 别名复用系统 State 属性包装器。

```sh
cd /Users/link/Desktop/timer
scripts/test-core.sh
scripts/build.sh
open "build/FocusDesk Dev.app"
```

`scripts/build.sh` 默认生成开发版；`development` 和 `dev` 等价。
需要更新日常版时，执行 `scripts/build.sh production`。
日常版产物位于 `build/production.noindex/FocusDesk.app`。
noindex 目录避免 Spotlight 再收录一份同名日常版。
退出 FocusDesk 后，再把该产物复制到“应用程序”覆盖安装副本。
不要把开发版改名为 FocusDesk；应用身份由 Bundle ID 决定。
记录保存在 Application Support，替换应用本体不会清空数据库。
两种构建共用源码，均使用 release 优化；开发身份不由优化等级决定。
脚本输出 Apple Silicon 原生应用，并添加本地 ad-hoc 签名。
它没有 Developer ID 签名、公证、App Store 发布或自动更新。
当前工程未启用 App Sandbox；启用后路径由系统重定向到容器。

脚本仅为当前进程指定工具链，不修改全局 `xcode-select`。
SDK 在其他位置时，用 `FOCUSDESK_SDK` 指定已安装路径。
卸载完整 Xcode 不影响这条构建路线；保留 `/Library/Developer/CommandLineTools`。
具体测试和运行证据见 [验收记录](docs/VERIFICATION.md)。

## 图标

图标定稿为 A9 原生白灰圆点版。
源文件为 `FocusDesk/Resources/FocusDesk.icon`，包含背景与两个矢量前景组。
GitHub 私有仓库 [focusdesk-icon-build](https://github.com/huxi7/focusdesk-icon-build) 使用完整 Xcode 编译图标。
本机无需下载 Xcode；打包复用 `Resources/CompiledIcon` 的 Assets.car 与 ICNS。
构建前校验源与产物摘要，素材变更后必须重新云端编译。
开发版与正式版共用图标，名称及 Bundle ID 继续区分身份。
云端工作流模板位于 `scripts/icon-build.yml`，只上传图标与编译脚本。

## 测试

运行全部业务、真实 SQLite 事务及磁盘重开、JSON 文件备份测试：

```sh
scripts/test-core.sh
```

该命令会编译全部正式应用源码，不再替换或排除数据库实现。
脚本为当前工具链显式加载 Swift Testing 插件，测试只写独立临时目录。
Xcode 工程作为可选入口保留，新增源码后可运行 `python3 scripts/generate_project.py` 更新。
Xcode Debug 使用开发版名称和 Bundle ID；Release 使用日常版。
只有运行附带的 XCUITest 才需要完整 Xcode；日常构建和使用无需它。
XCUITest 使用 `--ui-testing --show-test-panel`，隔离业务数据。
加入 `--ui-dark` 只改变该测试进程的外观。
`--test-data-directory <目录> --show-test-panel` 可验证真实磁盘重启。
隔离测试优先使用系统临时目录，避免桌面等受保护目录的应用权限干扰。
正常运行不传测试参数。

## 开发示例

本轮 Dev 已写入两周模拟数据，记录备注标有“模拟数据”。
独立工具 `scripts/seed-dev.sh --verify` 可验证样本。
`--write-empty-dev` 仅允许在 Dev 退出且数据库为空时写入。
写入前生成保护备份，不触及正式库，也不会每次启动自动添加。

## 数据与备份

数据目录位于 `~/Library/Application Support/`：

| 版本 | Bundle ID | 子目录 |
| --- | --- | --- |
| 日常版 FocusDesk | `local.focusdesk.app` | `FocusDesk/` |
| 开发版 FocusDesk Dev | `local.focusdesk.app.dev` | `FocusDesk-Dev/` |

两份目录分别保存以下文件；两版不自动复制或同步记录。
未打包的命令行构建和未知 Bundle ID 默认使用开发目录。

- `Workspace.sqlite` 及其 WAL/SHM 文件：正式 SQLite 业务库。
- `Backups/focusdesk-YYYY-MM-DD.json`：每日自动备份。
- `Backups/protection-*.json`：替换恢复前的保护快照。

应用在状态转换和运行中的低频检查点显式保存。
每次状态转换使用一个 SQLite 事务，失败则回滚。
数据库启用外键、单一运行记录约束、WAL 和 FULL 同步。
数据库版本由 `user_version` 标记，未知版本和损坏文件不自动清空。
检查点间隔为 30 秒。计时显示每秒更新，不每秒写盘。
备份保留最近七个有效日期；保护快照独立保留。
新文件通过写入和解码校验后，才替换同日旧文件并轮换日期。
损坏备份保留作为故障证据，不挤占七个有效备份名额。
这些备份仅保存在本机，不能抵御整机或磁盘丢失。

设置中的“导出备份”使用系统文件选择器。
运行中的导出是截至导出时刻的暂停副本，真实计时继续。
“从备份恢复”会先校验文件，再暂停当前记录并生成保护快照。
确认页展示记录数量、日期和替换影响。确认后一次提交全部替换。
取消恢复保持暂停。恢复含待确认区间的备份后，仍需人工核对。

格式为版本化 UTF-8 JSON：`schemaVersion: 2`，继续读取 V1 备份。
包含分类、记录及嵌套片段、统计时区、恢复依据、目标、倒计时和 `exportedAt`。
SQLite V2 在同一事务内升级 V1，不改写已有记录和片段。
V2 数据不能直接交给旧应用版本；旧版备份可以导入新版。
JSON 日期保存为 Unix epoch 毫秒数，保留小数精度。
SQLite 的日期列以 REAL 保存 Foundation 参考纪元秒数（2001-01-01 UTC），避免转换丢失精度。
损坏 JSON、未知版本、重复 ID、失效引用、未来和重叠片段均被拒绝。
不要只复制正在运行的 `.sqlite` 主文件；优先使用应用导出。

从初始 SwiftData 方案切换时，旧库的记录、片段和分类均为空。
旧 `Workspace.store`、WAL/SHM、测试替身与临时构建已按用户要求清理。
当前 SQLite 数据及有效自动备份保留。构建缓存会在下次构建时自动生成。
原版 JSON 备份格式保持兼容，可从设置中恢复。

## 文档

- [架构边界](docs/ARCHITECTURE.md)
- [验收与未验证边界](docs/VERIFICATION.md)
- [工作台交互与视觉规则](docs/WORKBENCH_DESIGN.md)
- [GEB 根地图](CLAUDE.md)

产品范围以原始 Plan 和用户后续确认的目标、倒计时、轻量回顾需求为准。
计划源文件只读取，工程、数据库和产物均不写入笔记库。
