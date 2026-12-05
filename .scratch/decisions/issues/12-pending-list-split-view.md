# 待刻录列表：落码左右分栏（票 #11 选定 C）

Type: task
Status: resolved

## 需求

票 #11 原型了三个变体，用户 2026-12-06 选定 **C 左右分栏**：左侧顶层条目清单 + 右侧选中项内容面板，顶层与目录内容彻底分离。

## 落码要点

- `DropZone` 改为左右分栏：左侧顶层清单（每行可删除、点击选中），右侧内容面板（目录显示完整树、文件显示信息）。
- 保留票 #06 语义：`pendingFiles` 顶层 URL 不变；目录只读展示、仅顶层可删；目录仍整体写入，不拆成文件列表。
- 右侧目录树递归展开（复用 `expandedPendingDirs`），子项只读、无删除按钮。
- 原型 `PendingListPrototype.swift` 与 `CASTBURN_PENDING_PROTOTYPE` 开发钩子落码后删除。

## 验收

- `swift build && swift run selftest`（94 项）全绿。
- GUI 截图验证：顶层清单、右侧树、删除按钮仅顶层、空态。

## Answer（2026-12-06）

- `DropZone` 改左右分栏：左侧顶层清单（点击选中、× 删除），右侧 `PendingDetailPanel`（目录显示完整树、文件显示大小 / 类型）。
- `AppModel` 新增 `selectedPending` / `selectPending(_:)`；`removeFile` 与 `startBurn` 同步清理选中与展开状态。
- 树行 `PendingTreeRow` 递归展开、子项只读无删除按钮；保留票 #06 语义：`pendingFiles` 顶层 URL 不变，目录仍整体写入。
- 原型 `PendingListPrototype.swift` 与 `CASTBURN_PENDING_PROTOTYPE` 开发钩子已删除。
- 验收：`swift build` + `swift run selftest`（94 项）全绿；GUI 截图 `experiments/work/ticket12-split.png` 验证分栏、目录树与删除按钮仅在顶层。

## Comments

- 2026-12-06 用户从票 #11 三变体中选定 C，开本票落码。
