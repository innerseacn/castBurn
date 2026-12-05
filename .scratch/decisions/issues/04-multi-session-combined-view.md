# 浏览光盘内容：多 session 一次性显示（先出原型）

Type: prototype
Status: resolved

## 需求

当前浏览器按 session 切换查看（缺省最新 session，一次只看一棵树）。能否将多个 session 的内容一次性显示出来？

## 原型要回答的设计问题

- 合并树的组织方式：按 session 分组展示，还是扁平合并（同名文件跨 session 冲突怎么呈现）？
- 导出语义：合并视图下导出选中项，导的是各 session 的原始文件吗？
- 多 session / 大树时的加载与展示性能是否可接受？

## 技术前提

- 引擎已有 `DiscReader`（session 清单 + 每 session 目录树、`-load lba` 导出），合并是纯展示层问题，不改读盘管线。

## Answer（2026-12-05）

原型阶段完成并已清理：`Sources/castburn/MultiSessionPrototype.swift`（PROTOTYPE 标注，一次性）、`CASTBURN_MSVIEW_PROTOTYPE` / `CASTBURN_MSVIEW_VARIANT` 开发钩子均在落码后删除；A/B/C、真实 fixture、6×1k 合成压测截图见 `experiments/work/msview-*.png`。`swift build` + `swift run selftest`（90 项）全绿。

1. **合并树组织：用户确认采用 B「最新覆盖的扁平合并」**（2026-12-05，已落码）：一个路径只显示最新 session 的版本，旧版本折叠为「N 个版本」，展开可见 session/大小/时间。A「按 session 分组的快照堆栈」同一路径重复出现、导航要逐段翻找；C「路径 × session 版本矩阵」能精确选版本，但 session 一多横向爆炸，只适合审计。B 最贴近「这个文件夹现在有什么」的心智。
2. **导出语义**：导的是各 session 的原始条目（引擎按 `-load lba <session 起点>` 导出），不是合并快照。B 默认只导出最新版本、保留盘内原路径；打开「导出时包含旧版本」后，被覆盖版本放 `旧版本/session-N/`，不覆盖最新文件。A/C 若勾选项跨多个 session，按 `session-N/` 分目录；同一 session 保留原路径。
3. **性能可接受**：真实 fixture（3 session / 8 唯一路径）合并 0.04 ms；合成压测（6 session × ~1050 项 = 6303 项 → 1658 唯一路径）合并 14.8–15.3 ms，`LazyVStack`/`List` 渲染滚动正常。瓶颈在逐 session xorriso 读取与首次 readcd dump，与是否合并无关。

**落码（main，2026-12-05）**：
- `DiscBrowserView.swift`：顶部新增「合并视图 / 按 session 查看」切换，缺省合并视图；**按用户要求保留原 session 切换器**（在「按 session 查看」模式下显示，切换从 load 时缓存的树取，不再重读）。
- `DiscBrowserModel`：load 时一次读入所有 session 的目录树，建 path→版本索引 + 父→子路径并集；工具栏显示逐 session 读取进度。
- 导出：合并模式默认导出最新版本并按原路径；勾「导出含旧版本」后被覆盖版本进 `旧版本/session-N/`（按 session 分组多次 extract）。session 模式导出逻辑保持原样。
- 原型临时代码（`MultiSessionPrototype.swift` + `CASTBURN_MSVIEW_PROTOTYPE` 钩子）已删除。
- `swift build` + `swift run selftest`（90 项）全绿；GUI 截图 `experiments/work/ticket04-merged.png`、`ticket04-session.png` 验证两种模式渲染（fixture-ms.iso，3 session）。

## Comments

- 2026-12-05 opencode 完成三变体原型 + 导出计划预览 + 性能面板；本次接手补跑构建/selftest 全绿，复核 A/B/C 与压测截图、逐分支核对导出计划逻辑。
- 2026-12-05 用户确认「方案二（B）落码并保留会话切换」；落码完成，见 Answer。原型里的导出计划预览 sheet 未落码——正式版用 NSOpenPanel + 按 session 分组 extract，导出语义与原型一致。
