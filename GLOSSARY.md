# castBurn

macOS 原生 GUI 应用：向光盘（CD/DVD）刻录数据文件。核心能力是追刻——UDF 文件、跨多个 session 持续追加，v1 不提供关闭（finalize）、不提供删除。

## Language

**追刻**（incremental burning）:
向已有刻录内容的光盘追加文件，技术上是在光盘上开启新 session 继续写入。
_Avoid_: 增量刻录、append（口语统一说"追刻"）

**数据光盘**:
仅存放数据文件（不含音视频）的 CD 或 DVD，文件系统为 UDF。
_Avoid_: 影音光盘、混合模式光盘

**关闭的盘**:
已 finalize 的光盘：session 已闭合，不能再追刻。对应 Windows 初始化光盘时选"CD/DVD 模式"的产物。
_Avoid_: finalized（技术词，口语统一说"关闭的盘"）

**合并视图**（merged view）:
读盘浏览器里把一张盘上多个 session 的目录树按路径合并成一个列表：一个路径只显一行，显示最新版本（session 号最大者），被覆盖的版本折叠。是产品语义而非显示技巧（票 #04 变体 B），因此由引擎 `MergedDiscView` 拥有。
_Avoid_: 多版本视图、聚合视图、合并的目录

**旧版本**（superseded version）:
合并视图中被更高 session 的同路径覆盖掉的那些版本；导出时可选带上，落到目标下的 `旧版本/session-N/`。
_Avoid_: 历史版本、备份版本

**盘节点**（BSD 节点）:
同一个盘在文件系统里的几种写法（CDBOW 给的短名 `disk4`、diskutil/mount 用的 `/dev/disk4`、直读用的原始节点 `/dev/rdisk4`）的统称；引擎里由 `DiscNode` 一处持有，短名是唯一存储形式，其余写法由它生成。
_Avoid_: 设备路径（会与 SCSI 地址混用）、盘符

**SCSI 地址**:
schily 工具（cdrecord/readcd）要的 `dev=IODVDServices/N` 形式，由 `cdrecord -inq` 探测派生；与盘节点是两套命名，不能互换。
_Avoid_: 设备节点、盘节点（两者都不是 SCSI 地址）

**读盘镜像**（disc mirror）:
一张盘已写区间的稀疏镜像，按 盘节点 + track 区间命名（`disc-disk4-0-320+93952-94384.img`），存在 `~/Library/Caches/dev.castburn/`；brew xorriso 没有 MMC 后端，只能读镜像，所以读真盘必须先弄出它，同一布局第二次读盘直接复用。由引擎 `DiscMirror` 拥有（见票 #15）。
_Avoid_: 临时镜像（它会被缓存复用，不是阅后即焚）、dump 文件、ISO（不是刻录用的输入镜像）

**烧录路线**（burn route）:
把文件写成光盘上一个 session 的两条实现：CDBOW（Apple DiscRecording.framework，DVD 会封盘）与路线 B（schily cdrecord，`-multi` 能保持盘 open 供追刻）。GUI 的「自动 / CDBOW / cdrecord」选择器选的就是它；两条路线由接缝 `BurnRunning` 统一，进度值是接缝的 `BurnProgress`。
_Avoid_: 引擎（在本仓会与 SwiftPM target 混用，UI 文案保留「引擎」是历史遗留）、后端、驱动器

**设备快照**（drive snapshot）:
一轮轮询看到的「哪些刻录设备 + 每台上的盘状态」，即 `DiscProbe.devices()` 的一次返回值。界面每轮由 `DriveWatch.reconcile` 决定跟哪台：上一轮那台还在就跟它，不在了按显示名跟（光驱烧录中会重枚举、BSD 节点会变，坑 19）。
_Avoid_: 设备列表（少了盘状态）、状态刷新（那是动作，不是值）

**烧录结果**（burn outcome）:
一轮轮询发现某条烧录路线到达终态后给用户的那一行：成功 = 「刻录完成」，失败 = 「刻录失败：…」，有诊断时再附「── 原始状态 ──」块（诊断文本由适配器给，空诊断就不摆那块）。由 `DriveWatch.outcome` 生成，GUI 只负责放哪条 banner。
_Avoid_: 完成提示、错误弹窗
