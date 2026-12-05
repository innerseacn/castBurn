# 刻录文件时无法通过拖放添加文件

Type: task
Status: resolved

## 问题

主界面（刻录视图）添加文件时，拖放文件不生效，只能走手动文件选择。

## 背景

- 历史修过一次 `onDrop` 时序 bug（见 AGENTS.md「已完成」），本次可能是复发或另一处路径问题。
- 涉及代码：`Sources/castburn/` 主视图的 onDrop / 文件列表逻辑。

## 要做的

1. 定位根因（先复现，确认是拖放事件未收到还是收到后未入列表）。
2. 修复并自测（拖文件夹 / 拖文件 / 拖到不同区域均生效）。

## Comments

- 2026-12-05 根因：macOS 26.7.1 上 `NSItemProvider.loadItem(forTypeIdentifier: "public.file-url")` 返回 `Data`（URL 字符串字节）而非 `URL` 对象，`item as? URL` 恒 nil，拖入文件被静默丢弃（drop 本身被接受，无报错）。进程内复现：`experiments/work/drop-load-test.swift`（同 API 对照：`loadFileRepresentation` 正常返回 URL）。
- 修复：`DropZone.onDrop` 改用 `loadDataRepresentation(forTypeIdentifier: "public.file-url")` + `String(data:encoding:.utf8)` + `URL(string:)` 取原始路径（第一版 `loadFileRepresentation` 不行——返回临时副本，文件名字面 "file URL" 且随后被清理）。`swift build && swift run selftest` 全绿（90 项）；AGENTS.md 踩坑 36。
- 2026-12-05 验证通过：真实 Finder 拖放，列表显示真实文件名。resolved。
