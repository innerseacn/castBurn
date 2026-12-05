# 清理项目垃圾、改进代码

Type: task
Status: open

## 需求

清理项目垃圾、改进代码。范围较宽，先盘点出清单，确认后再执行。

## 盘点方向（执行时核实）

- 仓库根杂项：`build/`（不在 .gitignore）、`icon.jpeg`（86KB，确认用途）、`.opencode/`（是否还需要）、`.DS_Store`
- `.gitignore` 覆盖是否完整（`dist/`、`.build/` 已忽略）
- `plans/`、`docs/` 中过期/冗余文档
- 代码层面：用 `codebase-design` 找可深化的模块、`improve-codebase-architecture` 流程推进；改动不得破坏 `swift build && swift run selftest`（90 项断言）

## 要做的

1. 出清理/改进清单（可拆子票）。
2. 确认后逐项执行，每项过 selftest。

## Comments
