# FocusDeskTests/
> L2 | 父级: ../CLAUDE.md

TestSupport.swift: 可控双时钟、失败存储、独立快照与基准计时，隔离真实用户数据；TestRig 可指定日界。
PanelChromeCapture.swift: 为仪式、提醒与庆祝捕获同一灰色背景上的真实合成。保留系统阴影，检测四角之外沿矩形出现的亮度锐边。
AppLanguageTests.swift: 验证双语匹配、计时切换、保存回滚、备份恢复和日期格式。
LanguageRenderingTests.swift: 离屏触发关于卡片的按钮验证邮箱复制。通过独立输出目录验收双语窄窗和工具栏。
AppIdentityTests.swift: 验证日常原库保留、开发记录隔离与同日备份互不覆盖。
SessionControllerTests.swift: 计时闭环、重复动作、正常退出与失败重试。
SessionCompletionTests.swift: 验证结束反馈、备注基线冲突、明确重新载入与失败重试。
RecoveryTests.swift: 检查点恢复、多段确认、反复重开与时钟跳变。
TimeMathTests.swift: 验证日交集、夏令时、秒精度、空记录、最早片段排序与当日汇总失效。
DayBoundaryTests.swift: 验证公历整数排序。H = 0 与午夜一致；H = 4 的跨日界、夏令时、月历、周起点、倒计时、设置与往返。
RecentItemsTests.swift: 验证最近事项移除与撤销、重用、清空、开工建议、SQLite 和备份兼容及导航。
EditingTests.swift: 补记、跨日修正、分类归属与非法草稿拒绝。
CategoryPaletteTests.swift: 验证颜色令牌分配、相近色错开、回绕、合法性、按创建顺序补色与 V4 备份导入。
CategoryTotalsTests.swift: 验证双窗口单遍累计、回拨、夏令时与逐日结果一致，以及有记录或被每日目标统计的分类禁止删除。
CategoryColorRenderingTests.swift: 验证令牌映射、按分类 ID 取令牌，以及时间轴、今日目标卡、分类选择、计划页与分配区的色点数量；从离屏位图识别圆形色块。
FocusHistoryTests.swift: 验证逐日历史、档位、连续天数、单日名次与概览目标可比范围；覆盖仪式、庆祝、菜单栏进度与一年规模基准。
FeedbackCoordinatorTests.swift: 验证先登记后庆祝、启动与改目标时只登记、失败重试、仪式到期与让位、补做、工作区替换，以及运行中不派生全量历史。试播零写入、保护与恢复，替换工作区丢弃让位中的旧仪式；试播中真实达成与登记失败重试。
CelebrationCardTests.swift: 验证非激活、退场重播隔离、紧凑尺寸、轻弹与静态完成态。静默验证音效时序、取消、双声道 PCM、峰值、首尾过渡和单声道兼容；可输出浅深色关键帧。
RitualPanelTests.swift: 验证非激活呈现、状态身份、让位、收束、定位与试播隔离；面板没有输入。默认校验正文占满窗口、单层玻璃与系统阴影；显式合成覆盖浅深色的未激活、取得焦点、调高和重开，检测矩形锐边。默认面板使用屏幕外区域。
GoalRingTests.swift: 验证进度量化与图像缓存、扇形起点与填充比例、模板与提示色、标题附件位置、无进度时与加环前一致，以及两秒三拍的帧序、重入、减少动态效果与停止。验证固定宽度、强调色圆心与高亮内描边像素。
ReviewDailyChartTests.swift: 验证纵轴容纳目标、标签避让、柱位命中、悬停气泡尺寸与位置、读屏达标说明、本期卡的同期比较与天数文案、对照横条比例与空时段文案；可渲染浅深色悬停态。
ReviewRhythmTests.swift: 验证节奏片段几何：比例、最小宽度、指针距离、最近片段吸附与气泡避让。
ReminderPanelTests.swift: 验证提醒样本、大号时长排版、提醒小标题与试播前的示例计时调整。通过原生宿主测量收工小卡的内容尺寸。
ReviewPeriodFactsTests.swift: 验证相同输入与仅账本变化不重算，全部统计输入和分钟推进后重新派生；结果与直接片段派生一致。验证“筛选之外是否有记录”只在所选分类为空而全部分类有投入时成立。
SnapshotCodecTests.swift: JSON 往返、运行副本冻结与替换事务失败。
SerializationPrecisionTests.swift: 小数 Date 往返、即时文件恢复与未来时间拒绝。
SQLiteTestAccess.swift: 独立 SQLite3 连接注入 trigger 故障并读取落盘证据。
PersistenceTests.swift: 验证写入锁、扩展列兼容、旧快照冲突、检查点性能与回滚、精确重开和坏库保留。
FocusPlanTests.swift: 验证计划交错、暂停余量、双语文案、跨日收工与分类范围。
ReviewInsightsTests.swift: 验证事项聚合、日时间轴、小时交集、回拨一致与夏令时边界；显式设日界 0。
ReviewPerformanceTests.swift: 验证原生侧栏身份与窗口边界。窗口固定在所有显示器外，不激活应用。Release 连续缩放覆盖概览、预览与设置，布局 P95 必须低于一帧 16.7 毫秒。
WorkbenchRenderingTests.swift: 检查工作台、设置与界面预览。验证窄窗分段、示例偏好跨页保留、行内失败和参数占位。
InterfacePreviewTests.swift: 验证预览开关关闭时拒绝入口、自用开关开启预览、内存示例隔离与编辑保护反馈。
WorkbenchNavigationTests.swift: 验证四页工具栏分段的静态背景、跨页回显、计划页编辑与草稿保护。
CategoryViewTests.swift: 验证分类新建配色、归档与恢复、空分类删除、有记录拒绝删除且错误可见、改色、累计窗口边界与刷新凭据。
PlanPersistenceTests.swift: 验证 V1–V4 到 V5 的原子迁移与分类补色、DDL 与完整快照校验回滚、计划和账本往返。
BackupTests.swift: 分级轮换、轮换时机、等价不重写、检查点不触发、写盘故障和手动导出；显式启用一年规模基准。
BackupRetentionTests.swift: 验证按日、周、月保留的并集、跨年 ISO 周与空缺月份。
LoginItemTests.swift: 提供离屏截图复用的假登录项，验证状态映射、失败回读、需要批准与错误转换。
PresenceMonitorTests.swift: 用假系统信号验证空闲、锁屏、唤醒、时钟异常与监听释放。
StatusItemTests.swift: 验证模式、开始事项预填、菜单栏样式和低频截止时刻。
StatusItemNativeTests.swift: 验证提醒外壳不创建或改写系统状态项；隔离验证主动提醒的完整玻璃轮廓、尺寸与焦点，合成截图必须取得真实 key 状态。
ReminderDataTests.swift: 验证提醒字段默认值、完整往返、非法输入与提交回滚；旧备份里的“明天第一件事”键被忽略。
ReminderSettingsTests.swift: 验证设置回读、行内失败与目标草稿。检查空闲和暂停示例的偏好回读、逐秒递增与固定累计。确认设置模块不含分类与目标编辑。
ReminderCoordinatorTests.swift: 验证保存后呈现、离场与窗口让位、动作去重和替换工作区后的账本恢复。
ReminderEngineTests.swift: 用可控时间验证开工、暂停、稍后与长暂停回归。验证历史事项预填、浮窗计数与配速仅影响菜单栏。
ReminderEngineBoundaryTests.swift: 验证收工、日界、夏令时、回拨及到达去重。
ReminderEngineDeliveryTests.swift: 验证浮窗更新与撤回。覆盖收工倒计时、达标、计时中、收束账本和过点边界。
ReminderEnginePresentationTests.swift: 验证配速文案、提示原因和状态切换；关闭配速后清除保底文案。
ReminderEngineLedgerTests.swift: 验证有序账本、回拨、轮次、稍后与最近事项恢复。旧额度不会拦截新提醒。
ReminderLedgerTests.swift: 验证账本校验、JSON 与 SQLite 精度、回滚和检查点备份频率。
ReminderPaceTests.swift: 验证历史样本筛选、目标分类、自动分界与不足七日的默认值。

使用 Swift Testing。所有存储与控制器操作受 MainActor 约束。
磁盘测试只创建独立临时目录，结束后删除该目录。
swift test 默认包含真实 SQLite 事务与重开测试。
scripts/test-core.sh 使用 CLT 当前 SDK，本轮为 27.2。
SDK 标识与最低运行版本由共享链接参数明确区分。
自动化测试通过不代表原生界面通过。

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
