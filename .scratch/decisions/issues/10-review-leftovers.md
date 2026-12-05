# 评审遗留小项：票 #03 文档结构与 eject 归属决策

Type: task
Status: resolved

## 问题

代码评审（`287662a...HEAD`）剩下的两处非代码项：一处文档格式违规，一处需要落决策以免反复争议。

## 背景

1. **票文件格式**：`docs/agents/issue-tracker.md:11` 规定「Comments 追加在文件底部」。票 #03（`.scratch/decisions/issues/03-dismiss-remount-hint.md`）把 `## Answer` 放在 `## Comments` 之后，`## Comments` 被夹在中间。票 #02 的 `## Answer` 在 Comments 之前，格式正确。
2. **eject 归属**：评审指出 `DiscReader`（`Sources/CastBurnEngine/DiscReader.swift`）是读盘枚举，`eject` 是盘操作，属 Divergent Change。但 eject 依赖 `mountedVolumes` / `unmountDisk`，搬走要么拆公共盘工具，要么留在原处。需要明确取舍，写进文档，别每轮评审重提。
3. **票 #03 行为与文字不符**：Answer 写「收起后工具栏出现常驻「解挂」入口」，实现是 `!mountedAt.isEmpty` 就渲染（`Sources/castburn/DiscBrowserView.swift:270`），收起前已在。要么改实现（收起后才显示），要么改票文字承认现状。

## 要做的

1. 调整票 #03 的文件结构，使 `## Answer` 在 `## Comments` 之前；不改历史内容。
2. 在 `GLOSSARY.md` 或 `docs/adr/` 记一条决策：盘操作（eject/unmount）归 `DiscReader` 还是抽 `DiscUtility`；若选保留，写明理由（复用挂载检测）。单条 ADR 即可。
3. 决定票 #03 的工具栏「解挂」是「始终显示」还是「收起后显示」：选一个，改实现或改票文字，二者对齐。
4. 验收：票文件格式与 `issue-tracker.md` 一致；决策有落点；实现与文字一致。

## Answer（2026-12-05）

1. 票 #03 的 `## Answer` 已移到 `## Comments` 之前（issue-tracker.md:11），历史条目保留；另按第 3 点微调解挂入口文字。
2. ADR-0001（`docs/adr/0001-eject-ownership.md`）：保留 `eject` / `unmountDisk` / `mountedVolumes` 在 `DiscReader`，不抽 `DiscUtility`——三者共用挂载检测与 `diskNode`，单一消费方，且票 #09 已把 UI 文案移回 GUI。
3. 解挂入口语义定为「挂载态始终显示」（提示条内 + 顶栏常驻），改票 #03 文字与实现对齐，不改代码。

验收：`swift build` + `swift run selftest`（94 项）全绿；票格式与 `issue-tracker.md` 一致。
