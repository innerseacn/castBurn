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
