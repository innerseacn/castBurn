# 待刻录列表：文件删除 + 目录层级显示

Type: task
Status: resolved

## 问题

主界面（刻录视图）的待刻录文件列表目前只能整批添加、不能挑选删除；拖入目录时只显示目录本身，看不到内部文件。

## 需求

1. 列表支持**删除文件**：单文件或多文件删除操作（勾选后删除 / 单项删除均可，实现时定）。
2. 拖入**目录**时展开显示**内部文件层级**（子目录/文件树状展示）。

## 背景

- 涉及代码：`Sources/castburn/CastBurnApp.swift` 的文件列表展示与 `pendingFiles` 状态。
- 注意：目录当前是作为单个 URL 交给刻录后端（CDBOW / cdrecord）整体写入的；列表层级展示是**显示层**需求，别改坏目录整体写入的行为（若展开显示后删除了目录内单个文件，需要定义刻录时到底写什么——实现时先想清楚语义，拿不准再问）。

## Answer（2026-12-05）

用户确认语义：**目录只读展示，仅顶层可删**——展开只是核对将要写入的内容，删除按钮只作用于顶层文件/文件夹；刻录输入 `pendingFiles` 不变，目录仍整体写入（盘内保留原目录结构）。

- `AppModel`：`pendingFiles` 仍是顶层 URL；新增 `expandedPendingDirs` 与 `removeFile(_:)`。
- `DropZone` / `PendingEntryView`（`Sources/castburn/CastBurnApp.swift`）：顶层行带删除按钮与浅色卡片背景、较大字号；目录用 `DisclosureGroup` 递归展开子树（目录在前、按名排序），子项按 `depth` 缩进、小字浅色、只读且无删除按钮（用户反馈「目录内容和目录外内容在一排」后补的视觉区分）；列表加 `ScrollView` 限高并标注「目录内文件仅供查看；删除请移除整个目录」。
- 目录枚举用 `FileManager`（依赖文件系统，非纯函数，放 GUI 层，不进引擎 selftest）。
- 验收：`swift build` + `swift run selftest`（94 项）全绿；GUI 截图 `experiments/work/ticket06-list.png`、`ticket06-nested.png` 验证单层与递归展开、删除按钮仅在顶层。

## Comments

- 2026-12-05 用户开票（#01 验证通过后的新需求）。
- 2026-12-05 用户确认「目录只读展示、仅顶层可删」，票背景第 18 行的语义分叉已定值，引擎与刻录输入未改。
