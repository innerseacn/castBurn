# 待刻录文件/目录列表视觉优化（先出原型）

Type: prototype
Status: resolved

## 需求

用户反馈主界面的待刻录列表「太丑」（2026-12-06）。票 #06 已解决功能（单项删除、目录只读展开）与基础层级区分，但视觉呈现仍需重做。先出可跑原型讨论方向，不直接改正式代码。

## 原型要回答的设计问题

- 列表形态：扁平列表 / 卡片网格 / 树形大纲 / 左右分栏（顶层条目 vs 目录内容）？
- 目录层级：逐层缩进树 / 可折叠分组 / 面包屑 / 只显示顶层 + 内部文件数徽章？怎样才不会让目录内外的内容看起来混在一排？
- 文件与目录的视觉区分：图标、颜色、字号、背景、元信息（大小 / 文件数 / 类型）如何取舍？当前「顶层卡片背景 + 子项小字浅色」是否够？
- 删除交互：每项 × 按钮 / 勾选后批量删除 / 右键菜单，哪种在不误删（目录仍整体写入）的前提下最顺手？
- 空间与状态：拖放区与列表是否分离？空态、刻录中、超长列表（滚动 / 折叠 / 性能）怎么处理？

## 技术前提

- 纯展示层：`pendingFiles`（顶层 URL）与刻录输入不变——票 #06 已定「目录只读展示、仅顶层可删」，目录仍整体写入（盘内保留原目录结构）。
- 涉及代码：`Sources/castburn/CastBurnApp.swift` 的 `DropZone` / `PendingEntryView` / `AppModel.pendingFiles`。
- 本环境 CLT 无 SwiftUI 宏插件：GUI 状态放 ObservableObject（`@Published` + `@StateObject`），别用 `@State` 家族（AGENTS.md 踩坑 28）。
- 原型一次性可跑 UI 草图，不进正式代码；用 `experiments/run-gui-bundle.sh` + env 钩子启动截图（AGENTS.md 踩坑 29）。

## 要做的

1. 出 2–3 个视觉变体原型（可切换），覆盖上面的设计问题。
2. 启动 GUI 截图，用户选定变体后再开落码票。

## Comments

- 2026-12-06 用户开票：票 #06 落码后反馈列表太丑，要求先出原型讨论视觉优化方向。
- 2026-12-06 原型完成：`Sources/castburn/PendingListPrototype.swift`（PROTOTYPE 标注，一次性，不进正式代码）。运行：`CASTBURN_PENDING_PROTOTYPE=1 ./experiments/run-gui-bundle.sh`，初始变体 `CASTBURN_PENDING_VARIANT=A|B|C`（缺省 A）；底部浮条 ←/→ 或键盘方向键切换，右侧面板列出各变体设计取舍与待讨论问题。
  - A 紧凑树形大纲：顶层卡片背景 + 子项逐层缩进小字（票 #06 现状的精致版，作对比基线）
  - B 分组卡片：2 列网格，每个顶层条目一张卡，目录内容只露前 3 项摘要、可展开，子项只读
  - C 左右分栏：左侧顶层清单 + 右侧选中项内容面板，完整树与元信息在右侧，彻底分离内外
  - 合成数据，删除只改原型状态；`pendingFiles` 语义与目录整体写入不变。
  - `swift build` + `swift run selftest`（94 项）全绿；三变体截图 `experiments/work/pending-proto-A.png`、`pending-proto-B.png`、`pending-proto-C.png`。
  - 待用户选定变体 → 另开落码票；原型代码与 dev hook 在落码后删除。
- 2026-12-06 用户选定 **C 左右分栏**，落码见票 #12（已完成）。原型 `PendingListPrototype.swift` 与 `CASTBURN_PENDING_PROTOTYPE` 钩子已删除；本票 resolved。
