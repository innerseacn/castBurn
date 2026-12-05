# 清理项目垃圾、改进代码

Type: task
Status: resolved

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

- 2026-12-05 盘点（认领后）：
  - **仓库杂项**：`build/icon.iconset/`（14 PNG / 3.6MB，被 git 跟踪）是 `Resources/AppIcon.icns` 的生成中间物，`scripts/package-app.sh` 只引用 `.icns` → 建议删目录并把 `build/` 加进 `.gitignore`。`icon.jpeg`（88KB，根目录）全仓无引用，疑似图标源素材，去留待确认。`plans/` 已空（原笔记已由其他票删除并提交）。`.DS_Store`、`dist/`、`.build/`、`experiments/work/` 均已被忽略；`.opencode/` 不存在。
  - **代码改进**：#07 浏览按钮门控回归 + 无 `bsdName` 时弹出按钮死点；#08 `diskNode` 三份重复归一 + selftest 断言 + AGENTS.md 项数；#09 eject 异步编排重复 + 引擎产 UI 文案 + 命名不一致；#10 票 #03 文档结构 + eject 归属 ADR + 解挂按钮显示与文字对齐。
  - `docs/` 5 个文件均有用途，不清理。selftest 90 项，`swift build && swift run selftest` 是唯一验证链。
  - 待用户确认执行范围后逐项执行、每项独立提交。
- 2026-12-05 执行完成（用户确认范围：删 build/ 与空 plans/、保留 icon.jpeg；07–10 全部执行），逐项独立提交：
  - `f0ed944` 删 build/icon.iconset（14 PNG / 3.6MB）+ 空 plans/，`.gitignore` 加 `build/`
  - `ba371b4` 票 #07 浏览按钮门控回归 + 弹出死按钮
  - `da9ca7d` 票 #08 `diskNode` 纯函数 + selftest 90 → 94 项 + AGENTS.md 同步
  - `25313fe` 票 #09 eject 编排去重 + 引擎/UI 分层纠正
  - `da90a4b` 票 #10 票 #03 文档结构 + ADR-0001 + 解挂入口文字对齐
  - 每项均过 `swift build && swift run selftest`（94 项）全绿；07–10 各写 Answer 并 resolve。
  - 保留 `docs/` 5 个文件、`icon.jpeg`；`.DS_Store`（含 `Sources/.DS_Store`）、`dist/`、`.build/`、`experiments/work/` 已在忽略规则内，未动。
