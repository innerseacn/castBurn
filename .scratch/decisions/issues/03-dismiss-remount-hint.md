# 浏览光盘内容页：可取消「解挂并重读」提示

Type: task
Status: resolved

## 需求

光盘浏览器在盘有挂载卷时会显示「解挂并重读」提示（含解挂按钮）。需要能取消/收起该提示，不让它持续占据界面。

## 背景

- 涉及代码：`Sources/castburn/DiscBrowserView.swift`。
- 提示存在的原因：macOS 只挂首 session，挂载态下读盘前需解挂（见踩坑 32）；但用户可能不想每次都被提示。

## 要做的

1. 给提示一个收起方式（如「不再提示」按钮或可折叠）。
2. 确认收起后读盘行为不受影响（需要时仍可解挂）。

## Answer

提示条右侧加「×」收起按钮；挂载态工具栏常驻「解挂」入口（提示条收起前已在，收起后仍保留），与实现一致。两者都调 `unmount()`（解挂后自动重读），读盘行为不变。真机挂载态 UI 未截图验证（需光盘在位），逻辑改动仅视图状态。

## Comments

- 2026-12-05 实现：提示条加「×」收起（`DiscBrowserModel.mountedHintDismissed`），挂载态顶栏常驻「解挂」按钮（带 help 文案），保证收起后仍能解挂重读。收起范围 = 本次浏览器窗口（模型生命周期）；重开浏览器会再提示一次，避免用户忘了为什么后续 session 不可见。`swift build` + `swift run selftest`（90 项）全绿。
- 2026-12-05 视觉验证：无光驱，用临时 `CASTBURN_FAKE_MOUNT` 钩子 + fixture 镜像启动 GUI（截图 `experiments/work/ticket03-banner.png`、`ticket03-dismissed2.png`），用户查看后确认通过；临时钩子已删除。
- 2026-12-05 文档对齐（票 #10）：`## Answer` 移到 `## Comments` 之前（issue-tracker.md:11）；解挂入口语义改为「挂载态始终显示」，与实现一致，不改代码。
