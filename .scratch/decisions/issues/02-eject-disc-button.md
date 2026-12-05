# 弹出光盘按钮（先出原型）

Type: prototype
Status: resolved

## 需求

需要一个按钮弹出光盘。

## 原型要回答的设计问题

- 按钮放哪：主界面 / 光盘浏览器页 / 两处都放？
- 盘处于挂载态时弹出：先自动解挂再弹出，还是提示用户？
- 无盘 / 无光驱时按钮状态：禁用还是隐藏？

## 技术前提

- 引擎可用 `diskutil eject`（读盘路径已在用 diskutil）；GUI 不 import DiscRecording，走引擎值类型 API。
- 原型：`prototype` skill，一次性可跑的 UI 草图验证交互，不落正式代码。

## Answer

**选定变体 C**（2026-12-05 用户确认）：
- 放哪：两处都放（主界面操作行 + 浏览器顶栏），文字按钮
- 挂载态：自动先解挂再弹出，不二次确认
- 无盘 / 无光驱：隐藏

落码（main）：
- 引擎：`DiscReader.eject(bsdName:)`（有挂载先 `diskutil unmountDisk` 再 `diskutil eject`，返回动作描述）+ `EngineError.ejectFailed(String)`
- 主界面：盘在位（非 noDrive/noMedia）时操作行显示「弹出光盘」，刻录中禁用；成功显示「光盘已弹出/已解挂并弹出」
- 浏览器：顶栏「弹出光盘」，成功后关浏览器回主界面（盘已出，内容过期）
- 原型分支：`prototype/eject-button`（throwaway，不进 main）
- `swift build` + selftest（90 项）全绿

## Comments

- 2026-12-05 原型完成：`Sources/castburn/EjectPrototype.swift`（PROTOTYPE 标注，一次性）。四个变体覆盖三个设计问题：
  - A：主界面操作行（文字按钮）· 自动解挂再弹出 · 无盘时隐藏
  - B：浏览器顶栏（图标按钮）· 挂载时弹确认框 · 无盘时禁用
  - C：两处都放（文字按钮）· 自动解挂再弹出 · 无盘时隐藏
  - D：状态卡片内（文字按钮）· 挂载时弹确认框 · 无盘时禁用
  - 运行：`CASTBURN_EJECT_PROTOTYPE=1 ./experiments/run-gui-bundle.sh`（初始变体 `CASTBURN_EJECT_VARIANT=A|B|C|D`）；底部浮条 ←/→ 或键盘方向键切换；弹出是 stub（只写日志，不真跑 diskutil eject）；右侧黄框面板模拟盘状态/挂载态。
  - `swift build` + selftest（90 项）全绿；已启动验证渲染（截图 experiments/work/proto-A.png）。
  - 待用户选定变体 → 落正式按钮 + 记决策。
